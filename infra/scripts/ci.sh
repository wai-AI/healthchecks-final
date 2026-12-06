#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

units=(network database manage web worker ingress monitoring)

select_units() {
  local before="$1" after="$2" environment unit changed changes
  if [[ "$before" =~ ^0+$ ]]; then
    before="$(git hash-object -t tree /dev/null)"
  fi
  changes="$(git diff --name-only --no-renames "$before" "$after")"
  for environment in dev prod; do
    local selected=()
    for unit in "${units[@]}"; do
      while IFS= read -r changed; do
        case "$changed" in
          infra/environments/"$environment"/manage/image-uri.txt)
            case "$unit" in
              manage|web|worker) selected+=("$unit"); break ;;
            esac
            ;;
          .github/workflows/infra.yml|infra/scripts/ci.sh|infra/root.hcl|infra/modules/"$unit"/*|infra/environments/"$environment"/"$unit"/*)
            selected+=("$unit")
            break
            ;;
        esac
      done <<< "$changes"
    done
    printf '%s=%s\n' "$environment" "${selected[*]}" >> "$GITHUB_OUTPUT"
  done
}

run_unit() (
  local environment="$1" unit="$2" operation="$3"
  local label="$environment/$unit" plan="$RUNNER_TEMP/$environment-$unit.tfplan"
  local output="$plan.log"

  if [[ "$operation" == plan ]]; then
    terraform fmt -check -diff "infra/modules/$unit"
    terragrunt hcl fmt --check --file="infra/environments/$label/terragrunt.hcl"
    tflint --chdir="infra/modules/$unit" \
      --disable-rule=terraform_required_version \
      --disable-rule=terraform_required_providers
    docker run --rm -v "$GITHUB_WORKSPACE/infra/modules/$unit:/scan:ro" \
      aquasec/trivy:0.77.0@sha256:6c905f47039ccead7e05e9c452b9a880e02d5a410d7eb6b70fa71fd9f7f54a36 \
      config --exit-code 0 /scan
  fi

  cd "infra/environments/$label"
  local tg=(terragrunt run --tf-forward-stdout --log-level error --)
  if [[ "$operation" == plan ]]; then
    "${tg[@]}" validate -no-color
  fi

  printf '\n### %s\n' "$label" >> "$INFRA_SUMMARY"
  if ! "${tg[@]}" plan -input=false -no-color -lock-timeout=60s -out="$plan" >"$output" 2>&1; then
    sed -n 's/^[^[:alnum:]]*Error: /Error: /p' "$output" >&2
    return 1
  fi
  "${tg[@]}" show -json "$plan" > "$plan.json"
  {
    echo '~~~text'
    jq -r '
      [.resource_changes[]? | select(.mode == "managed" and .change.actions != ["no-op"])] as $changes
      | ($changes[] | "\(.change.actions | join("+")) \(.address)"),
        "Plan: \([$changes[] | select(.change.actions | index("create"))] | length) to add, \([$changes[] | select(.change.actions | index("update"))] | length) to change, \([$changes[] | select(.change.actions | index("delete"))] | length) to destroy."
    ' "$plan.json"
    echo '~~~'
  } >> "$INFRA_SUMMARY"

  if [[ "$operation" == apply ]]; then
    if ! "${tg[@]}" apply -input=false -no-color -lock-timeout=60s "$plan" >"$output" 2>&1; then
      sed -n 's/^[^[:alnum:]]*Error: /Error: /p' "$output" >&2
      return 1
    fi
    printf '\nApplied the saved plan for `%s`.\n' "$label" >> "$INFRA_SUMMARY"
  fi
)

mode="${1:?Expected changes, plan or apply}"
case "$mode" in
  changes)
    select_units "${2:?Missing base commit}" "${3:?Missing head commit}"
    ;;
  plan|apply)
    environment="${2:?Missing environment}"
    case "$environment" in dev|prod) ;; *) exit 2 ;; esac
    shift 2
    for unit in "$@"; do
      case "$unit" in network|database|manage|web|worker|ingress|monitoring) ;; *) exit 2 ;; esac
      echo "=== $environment/$unit ==="
      run_unit "$environment" "$unit" "$mode"
    done
    ;;
  *) exit 2 ;;
esac
