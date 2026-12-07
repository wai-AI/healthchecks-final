# Оцінка AWS на місяць

`us-east-1`, 730 годин, USD до кредитів і податків. Це модель навчального навантаження.

| Сервіс | Припущення dev / prod | Dev | Prod |
|---|---|---:|---:|
| Aurora Standard v2 | Один writer, 0.5 / 0.75 середніх ACU, 10 / 20 GB, 1 / 3 млн I/O | 45.00 | 68.30 |
| PrivateLink | 2 / 3 endpoint-AZ, 0.6 / 2 GB | 14.61 | 21.92 |
| Lambda | 10 тис. / 100 тис. web-викликів, стільки ж authorizer, 43 800 sendalerts по 16 с, 730 sendreports, 31 manage | 4.71 | 4.90 |
| HTTP API | 10 тис. / 100 тис. запитів | 0.01 | 0.10 |
| CloudFront | 0.5 / 5 GB і ті самі запити в межах квоти pay-as-you-go | 0.00 | 0.00 |
| CloudWatch | 1 dashboard, 10 alarms, 3 custom metrics, 0.3 / 1.5 GB ingest разом з Flow Logs | 5.05 | 5.68 |
| Secrets Manager | 3 секрети, 100 тис. / 120 тис. calls | 1.70 | 1.80 |
| SES | 100 / 1 000 листів, сценарій Essentials | 0.02 | 0.16 |
| S3 access logs | 0.1 / 0.5 GB і 1 тис. / 5 тис. PUT | 0.01 | 0.04 |
| X-Ray | 2 тис. / 20 тис. записаних traces | 0.01 | 0.10 |
| Scheduler | 44 561 запуск на середовище, в межах квоти | 0.00 | 0.00 |
| **Разом** | До округлення окремих рядків | **71.12** | **103.00** |

Спільно ECR близько $0.50 і S3 state близько $0.05. Разом приблизно **$175/місяць** до кредитів. SNS, неекспортований сертифікат ACM, IAM і VPC без NAT не дають істотних витрат за цього сценарію. Фактичні дані залежать від ACU, логів, міжзонного трафіку й кредитів.

[CSV AWS Pricing Calculator](aws-pricing-calculator.csv) підтверджує **$149.83/місяць** за Aurora й PrivateLink. Prod endpoints представлені трьома endpoint-AZ. Рядки VPN з нульовою вартістю сформовані калькулятором. Інші позиції пораховано за публічними тарифами.

[Форма Calculator](https://calculator.aws/#/estimate) · [Aurora](https://aws.amazon.com/rds/aurora/pricing/) · [PrivateLink](https://aws.amazon.com/privatelink/pricing/) · [Lambda](https://aws.amazon.com/lambda/pricing/) · [API Gateway](https://aws.amazon.com/api-gateway/pricing/) · [CloudWatch](https://aws.amazon.com/cloudwatch/pricing/) · [SES](https://aws.amazon.com/ses/pricing/) · [Secrets Manager](https://aws.amazon.com/secrets-manager/pricing/) · [S3](https://aws.amazon.com/s3/pricing/) · [ECR](https://aws.amazon.com/ecr/pricing/) · [CloudFront](https://aws.amazon.com/cloudfront/pricing/pay-as-you-go/) · [EventBridge](https://aws.amazon.com/eventbridge/pricing/).
