# Runbook Healthchecks

~~~bash
export AWS_PROFILE=aws-learning AWS_REGION=us-east-1
stage=dev # або prod
name="pavlo-hc-$stage"
site="https://$stage.pavlo-hc.dynv6.net"
aws sts get-caller-identity
~~~

## 1. CloudFront 5xx або високий p95

**Симптом.** Збій `/health`, alarm CloudFront або API latency. **Діагностика.** `curl -i "$site/health"`, `dig +short CNAME "${site#https://}"`, `aws logs tail "/aws/apigateway/$name-http" --since 15m`. Перевір ACM і regional origin. **Відновлення.** Поверни правильний CloudFront CNAME або виправ origin config через ingress plan. Якщо збій збігся з релізом, перевір відкат.

## 2. Web Lambda errors або throttles

**Симптом.** Помилки Lambda або відсічені виклики. **Діагностика.** `aws lambda get-alias --function-name "$name-web" --name live`, `aws logs tail "/aws/lambda/$name-web" --since 15m`. Зістав `ConcurrentExecutions`, `Throttles`, init duration та connections Aurora. **Відновлення.** Відкоти регресію через alias або обмеж джерело трафіку, якщо вперся в конкурентність чи БД.

## 3. Aurora недоступна або вичерпує ACU

**Симптом.** Помилки підключення, alarm ACU або CPU. **Діагностика.** `aws rds describe-db-clusters --db-cluster-identifier "$name"`, логи PostgreSQL, графіки CPU/ACU/connections. Звір статус секрету, writer endpoint і SG на TCP 5432. **Відновлення.** Виправ SG, DNS чи секрет відповідно до повідомлення. При перевантаженні спочатку зменш навантаження і перевір запити.

## 4. Worker не надсилає алерти

**Симптом.** Alarm `$name-worker-heartbeat` або зникли листи Healthchecks. **Діагностика.** `aws logs tail "/aws/lambda/$name-worker" --since 15m`. Звір Scheduler і записи `hc_worker_completed`, `already_running` та помилки SMTP. **Відновлення.** Виправ розклад, IAM або доступ до БД/SMTP. Перевір повернення heartbeat і доставку листа на тестову dev-перевірку.

## 5. SES відхиляє SMTP

**Симптом.** SMTP 554, bounce або complaint. **Діагностика.** `aws sesv2 get-account`, `aws sesv2 get-email-identity --email-identity mail.pavlo-hc.dynv6.net`, `aws secretsmanager list-secret-version-ids --secret-id "$name/ses-smtp"`. Звір `AWSCURRENT`, DKIM, отримувача sandbox і IAM помилку SendRawEmail. **Відновлення.** Підтвердь отримувача, полагодь права або заповни секрет [seed-скриптом](../deploy/ses/seed_smtp.py). Якщо вже є IAM key і секрет порожній, після перевірки використай штатний режим `--recover`.

## 6. Міграції не завершилися

**Симптом.** `FunctionError`, pending migrations або alarm manage. **Діагностика.** `aws logs tail "/aws/lambda/$name-manage" --since 15m`. Звір digest, стан БД і секрет. **Відновлення.** Усунь помилку й повтори міграцію. Перед перемиканням alias перевір `pending_migrations: 0` та сумісність схеми з попереднім релізом.

## 7. Відкат релізу

**Симптом.** Smoke-test або реальні запити не проходять після релізу. **Діагностика.** Знайди попередню версію в Summary Actions і перевір, чи її вже повернув deploy-скрипт. **Відновлення.** Задай номер перевіреної версії в `previous_version` і виконай.

~~~bash
revision="$(aws lambda get-alias --function-name "$name-web" --name live \
  --query RevisionId --output text)" &&
aws lambda update-alias --function-name "$name-web" --name live \
  --function-version "$previous_version" --revision-id "$revision" &&
curl -fsS "$site/health"
~~~

За потреби поверни worker image через `aws lambda update-function-code --function-name "$name-worker" --image-uri "$previous_image"`. Для відновлення схеми PostgreSQL потрібна окрема процедура.

## 8. Terragrunt plan падає в CI

**Симптом.** AccessDenied або lock. **Діагностика.** У логах визнач середовище, ресурс, дію IAM і роль. Для prod VPC Flow Logs перевір читання конкретної ролі й політики. Для lock звір активні запуски та remote state. **Відновлення.** Внеси вузьке IAM-виправлення через account unit. Знімай stale lock лише після підтвердження, що процес вже завершився.
