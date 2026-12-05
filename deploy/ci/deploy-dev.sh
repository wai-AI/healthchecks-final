#!/usr/bin/env bash
set -Eeuo pipefail

: "${IMAGE_URI:?Missing digest from the publish job}"
: "${DEV_SMOKE_PING_URL:?Set the DEV_SMOKE_PING_URL GitHub Actions secret}"
: "${DEV_SMOKE_API_KEY:?Set the DEV_SMOKE_API_KEY GitHub Actions secret}"

readonly repo='022784798189.dkr.ecr.us-east-1.amazonaws.com/pavlo-healthchecks'
readonly site='https://dev.pavlo-hc.dynv6.net'
readonly manage='pavlo-hc-dev-manage'
readonly web='pavlo-hc-dev-web'
readonly worker='pavlo-hc-dev-worker'
readonly digest="${IMAGE_URI#"$repo@sha256:"}"
[[ "$IMAGE_URI" == "$repo@sha256:$digest" && "$digest" =~ ^[a-f0-9]{64}$ ]]
readonly ping_url="${DEV_SMOKE_PING_URL%/}"
readonly check_id="${ping_url##*/}"
[[ "$ping_url" == "$site/ping/$check_id" ]]
[[ "$check_id" =~ ^[0-9a-f-]{36}$ ]]

update_image() {
  local function_name="$1" target="$2" current status
  read -r current status < <(
    aws lambda get-function --function-name "$function_name" \
      --query '[Code.ResolvedImageUri, Configuration.LastUpdateStatus]' --output text
  ) || return
  if [[ "$status" == "InProgress" ]]; then
    aws lambda wait function-updated-v2 --function-name "$function_name" || return
    current="$(aws lambda get-function --function-name "$function_name" \
      --query 'Code.ResolvedImageUri' --output text)" || return
  fi
  if [[ "$current" != "$target" || "$status" == "Failed" ]]; then
    aws lambda update-function-code --function-name "$function_name" \
      --image-uri "$target" --no-publish --query LastUpdateStatus --output text || return
    aws lambda wait function-updated-v2 --function-name "$function_name" || return
  fi
}

check_ping_count() {
  curl --silent --show-error --fail --max-time 20 \
    --header "X-Api-Key: $DEV_SMOKE_API_KEY" \
    "$site/api/v3/checks/$check_id" |
    jq -er 'select(.name == "ci-smoke") | .n_pings | select(type == "number")'
}

# Confirm the dedicated check and API key before changing the running services.
before="$(check_ping_count)"
response_file="$(mktemp "${RUNNER_TEMP:-/tmp}/healthchecks-migrate.XXXXXX")"
previous_version=''
switched_revision=''
previous_worker_image=''
rollback_on_failure() {
  local result=$?
  trap - EXIT
  rm -f "$response_file"
  if (( result != 0 )) && [[ -n "$switched_revision" ]]; then
    if aws lambda update-alias --function-name "$web" --name live \
      --function-version "$previous_version" --revision-id "$switched_revision" \
      --query FunctionVersion --output text; then
      echo "::warning::Restored the previous web version after a failed deployment."
    else
      echo "::error::Could not restore the alias. Check the current live revision."
    fi
  fi

  if (( result != 0 )) && [[ -n "$previous_worker_image" ]]; then
    if update_image "$worker" "$previous_worker_image"; then
      echo "::warning::Restored the previous worker image."
    else
      echo "::error::Could not restore the previous worker image."
    fi
  fi
  exit "$result"
}
trap rollback_on_failure EXIT

update_image "$manage" "$IMAGE_URI"
invoke="$(aws lambda invoke --function-name "$manage" \
  --cli-binary-format raw-in-base64-out --payload '{"action":"migrate"}' \
  --cli-read-timeout 150 "$response_file" --output json)"
jq -e '.StatusCode == 200 and (has("FunctionError") | not)' <<<"$invoke" >/dev/null
jq -e '.database == "healthchecks" and .pending_migrations == 0' "$response_file" >/dev/null

alias="$(aws lambda get-alias --function-name "$web" --name live --output json)"
previous_version="$(jq -er .FunctionVersion <<<"$alias")"
alias_revision="$(jq -er .RevisionId <<<"$alias")"
live_image="$(aws lambda get-function --function-name "$web" --qualifier live \
  --query 'Code.ResolvedImageUri' --output text)"
deployed_version="$previous_version"
if [[ "$live_image" != "$IMAGE_URI" ]]; then
  update_image "$web" "$IMAGE_URI"
  description="healthchecks-image:$digest"
  deployed_version="$(aws lambda list-versions-by-function --function-name "$web" \
    --query "Versions[?Description=='$description'] | [0].Version" --output text)"
  if [[ "$deployed_version" == "None" || -z "$deployed_version" ]]; then
    deployed_version="$(aws lambda publish-version --function-name "$web" \
      --description "$description" --query Version --output text)"
  fi
  [[ "$deployed_version" =~ ^[0-9]+$ ]]
  candidate_image="$(aws lambda get-function --function-name "$web" --qualifier "$deployed_version" \
    --query 'Code.ResolvedImageUri' --output text)"
  [[ "$candidate_image" == "$IMAGE_URI" ]]
  switched_revision="$(aws lambda update-alias --function-name "$web" --name live \
    --function-version "$deployed_version" --revision-id "$alias_revision" \
    --query RevisionId --output text)"
fi

worker_image="$(aws lambda get-function --function-name "$worker" \
  --query 'Code.ResolvedImageUri' --output text)"
if [[ "$worker_image" != "$IMAGE_URI" ]]; then
  previous_worker_image="$worker_image"
  update_image "$worker" "$IMAGE_URI"
fi
curl --silent --show-error --fail --max-time 30 --location --max-redirs 3 "$site/" >/dev/null
curl --silent --show-error --fail --max-time 30 "$site/accounts/login/" >/dev/null
health="$(curl --silent --show-error --fail --max-time 30 "$site/health")"
[[ "$health" == "OK" ]]
ping="$(curl --silent --show-error --fail --max-time 30 \
  --data "CI smoke test: ${GITHUB_RUN_ID:-manual}" "$ping_url")"
[[ "$ping" == "OK" ]]
after="$(check_ping_count)"
if (( after <= before )); then
  echo "::error::Healthchecks did not record the deployment smoke ping."
  exit 1
fi
printf 'Dev deployed web version %s (previous %s). Ping recorded.\n' \
  "$deployed_version" "$previous_version"
if [[ -n "${GITHUB_STEP_SUMMARY:-}" ]]; then
  printf '\nDev web version: `%s` (previous: `%s`)\n\nSmoke ping recorded.\n' \
    "$deployed_version" "$previous_version" >>"$GITHUB_STEP_SUMMARY"
fi
