# Healthchecks на AWS Lambda

Навчальне розгортання [Healthchecks v5.0.3](https://github.com/healthchecks/healthchecks/tree/v5.0.3) в AWS `us-east-1`. Застосунок приймає пінги періодичних задач і повідомляє про збої або пропущені пінги.

| Env | URL | VPC | Aurora PostgreSQL 17.9 | Логи Lambda / API |
|---|---|---|---|---|
| dev | [dev](https://dev.pavlo-hc.dynv6.net/) | `10.42.0.0/16` | 1 writer, 0.5–2 ACU | 7 днів |
| prod | [prod](https://prod.pavlo-hc.dynv6.net/) | `10.43.0.0/16` | 1 writer, 0.5–4 ACU | 30 днів |

![Архітектура Healthchecks](docs/architecture.svg)

[Схема draw.io](docs/architecture.drawio) · [Runbook](docs/runbook.md) · [ADR](docs/adr.md) · [Витрати](docs/costs.md)

CloudFront передає HTTPS-запити до API Gateway HTTP API. Lambda authorizer перевіряє службовий заголовок. API викликає alias `live` приватної web Lambda. Web, manage і worker використовують один arm64-образ ECR. PostgreSQL доступний через TLS `verify-full`. Secrets Manager і SES SMTP доступні через interface endpoints. EventBridge Scheduler запускає `sendalerts` щохвилини, `sendreports` щогодини та `prunetokenbucket` о 03:00 UTC.

## Розгортання

Потрібні Terraform `1.16.0`, Terragrunt `1.1.4`, AWS CLI v2, Python 3 і `jq`. Версії зафіксовані в [`.tool-versions`](.tool-versions). Використовуй профіль `aws-learning` і регіон `us-east-1`. Для іншого AWS-акаунта адаптуй домени, ECR URI, ARN та GitHub OIDC subject.

1. **Bootstrap.** Створи або перевір GitHub OIDC provider `token.actions.githubusercontent.com` з audience `sts.amazonaws.com`. Задай `TF_VAR_budget_usd` і `TF_VAR_budget_email`. Застосуй план у [`infra/bootstrap/account`](infra/bootstrap/account) для бюджету, ECR та CI-ролей. [`root.hcl`](infra/root.hcl) генерує backend S3 з шифруванням, версіями й lockfile. Ключ state залежить від шляху компонента.
2. **DNS.** Застосуй план у [`infra/bootstrap/dns`](infra/bootstrap/dns). Додай записи ACM і SES DKIM. Дочекайся ACM `ISSUED` і звір ARN у конфігурації ingress обох середовищ.
3. **VPC й Aurora.** Застосуй план `infra/environments/<env>/network`. Для нового кластера у Free Plan створи Aurora Express через `aws rds create-db-cluster --engine aurora-postgresql --with-express-configuration --db-cluster-identifier pavlo-hc-<env>`. Імпортуй існуючі SG, кластер та writer. Перед застосуванням плану `database` перевір, що кластер і writer залишаються в state без заміни.
4. **Застосунок.** Візьми URI з digest із job `publish` та запиши в `infra/environments/<env>/manage/image-uri.txt`. Застосуй `manage`, виклич `init-db`, `migrate` та `provision-web-user` у цьому порядку. Очікуй `pending_migrations: 0` і `verified: true`. З кореня репозиторію запусти `python3 deploy/ses/seed_smtp.py <env>`. Далі застосуй `web`, `worker`, `ingress` і `monitoring`. Для останнього задай `HC_ALERT_EMAIL` і підтвердь SNS-підписку.
5. **GitHub.** Налаштуй environments `dev-plan` і `prod` відповідно до OIDC policies. У `prod` обмеж деплой гілкою `main` і додай required reviewer. Для dev створи перевірку `ci-smoke`. Задай secrets `DEV_SMOKE_PING_URL`, `DEV_SMOKE_API_KEY` з read-only ключем і `HC_ALERT_EMAIL`.

Типовий цикл із каталогу компонента.

~~~bash
export AWS_PROFILE=aws-learning AWS_REGION=us-east-1
terragrunt run -- plan -out=component.tfplan
terragrunt run -- show component.tfplan
# Після перегляду плану
terragrunt run -- apply component.tfplan
~~~

### Aurora Express

Express створює writer автоматично. Якщо після створення `VPCNetworkingEnabled=false`, перевір AZ writer та наявність ізольованої підмережі в DB subnet group. З каталогу `infra/environments/<env>/database` задай `stage` і фактичний `db_sg_id` цільової VPC. Для існуючої бази перевір state перед імпортом.

~~~bash
cluster="pavlo-hc-$stage"
aws rds describe-db-instances --db-instance-identifier "$cluster-instance-1" \
  --query 'DBInstances[0].AvailabilityZone' --output text
# Для нового кластера, який Express залишив за межами VPC
aws rds modify-db-cluster --db-cluster-identifier "$cluster" \
  --enable-vpc-networking --no-enable-internet-access-gateway \
  --db-subnet-group-name "$cluster" --vpc-security-group-ids "$db_sg_id" \
  --apply-immediately
aws rds wait db-cluster-available --db-cluster-identifier "$cluster"
aws rds describe-db-clusters --db-cluster-identifier "$cluster" \
  --query 'DBClusters[0].{VPC:VPCNetworkingEnabled,Gateway:InternetAccessGatewayEnabled,Secret:MasterUserSecret.SecretStatus}'
terragrunt run -- import 'aws_security_group.database["db"]' "$db_sg_id"
terragrunt run -- import aws_rds_cluster.postgresql "$cluster"
terragrunt run -- import aws_rds_cluster_instance.writer "$cluster-instance-1"
~~~

Якщо Express створив кластер без керованого секрету RDS, увімкни його через `aws rds modify-db-cluster --db-cluster-identifier "$cluster" --master-user-authentication-type password --manage-master-user-password --apply-immediately` і дочекайся статусу `active`. Для початкових операцій передавай manage Lambda payload `{"action":"init-db"}`, потім `migrate` і `provision-web-user`. Приклад першого виклику.

~~~bash
response="$(mktemp)"
aws lambda invoke --function-name "pavlo-hc-$stage-manage" \
  --cli-binary-format raw-in-base64-out --cli-read-timeout 150 \
  --payload '{"action":"init-db"}' "$response"
cat "$response"
rm -f "$response"
~~~

### DNS для ментора

| Запис | Значення |
|---|---|
| CNAME `dev.pavlo-hc.dynv6.net` | `d1jutiafdlq7rd.cloudfront.net.` |
| CNAME `prod.pavlo-hc.dynv6.net` | `d35gbqirobvx5i.cloudfront.net.` |
| ACM validation CNAME | `terragrunt run -- output -json acm_dns_records` у `infra/bootstrap/dns`. Залишити для оновлення сертифіката. |
| SES DKIM CNAME | `aws sesv2 get-email-identity --email-identity mail.pavlo-hc.dynv6.net --query DkimAttributes`. Кожен `<token>._domainkey.mail.pavlo-hc.dynv6.net` вказує на `<token>.<SigningHostedZone>.`. |

Після повторного створення ingress звір CNAME з output `cloudfront_domain`. Для SES sandbox підтвердь адресу тестового отримувача.

## CI/CD і докази

- [Infrastructure](.github/workflows/infra.yml) виконує fmt, TFLint, Trivy config, validate і план змінених компонентів у PR. Merge запускає dev apply. Prod apply очікує схвалення. План і apply використовують окремі OIDC-ролі. [PR #2 і план](https://github.com/wai-AI/healthchecks-final/pull/2#issuecomment-7463637541) · [Успішний apply і схвалення prod](https://github.com/wai-AI/healthchecks-final/actions/runs/47693332347).
- [Application](.github/workflows/app.yml) збирає і сканує один arm64-образ, тестує пінги з PostgreSQL та публікує Git SHA tag в ECR. Деплой застосовує міграції перед перемиканням `live`. Dev підтверджує реєстрацію тестового пінгу через API. Prod після схвалення використовує той самий digest. [Успішна промоція](https://github.com/wai-AI/healthchecks-final/actions/runs/47688079561).
- Якщо smoke-test падає після перемикання, [deploy.sh](deploy/ci/deploy.sh) намагається відкотити web alias і worker image. Ручні дії описані в [runbook](docs/runbook.md#7-відкат-релізу).
- Обидва `/health` повернули `200 OK` 7 грудня 2026 року. Окремо перевірено `401` на прямому origin без службового заголовка, TLS 1.3 до БД, доставку SES та SNS в dev. У prod підтверджено SNS і записи успішного `sendalerts`.

## Межі розгортання

AWS Free Plan обмежив бекапи одним днем і відхилив RDS Proxy. Обидві Aurora мають по одному writer. Створення Express, імпорт та початкове заповнення секретів потребують окремих кроків. Із CI застосовуються оновлення в межах IAM-прав на поточні ресурси. Для обґрунтування 512 MB у web Lambda потрібні порівняльні вимірювання. Перед teardown збережи дані для захисту, переглянь destroy-план і врахуй `skip_final_snapshot = true` для Aurora та наявність об’єктів у prod bucket логів.

Для демо відкрий обидва `/health`, покажи dev ping у UI, worker heartbeat у CloudWatch і ручне схвалення prod в Actions. Документація застосунку доступна в [upstream README](https://github.com/healthchecks/healthchecks/blob/v5.0.3/README.md).
