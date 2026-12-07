# Архітектурні рішення

## ADR 1. Lambda Web Adapter і HTTP API

Django працює через Gunicorn у Lambda. CloudFront дає HTTPS, HTTP API додає маршрути, access logs та authorizer, який перевіряє службовий заголовок. Прямий origin відхиляє запити без авторизації. Function URL із OAC був простішою альтернативою. HTTP API додає окрему плату й timeout інтеграції 30 секунд. Статику віддає застосунок. CloudFront cache вимкнено, оскільки спільний behavior обслуговує сесії, CSRF, API та пінги.

## ADR 2. Aurora Express і прямий TLS

Free Plan відхилив створення Proxy і семиденний retention. Кожне середовище отримало один приватний writer з TLS `verify-full`. Manage використовує керований RDS master secret, застосунок має окремого користувача `hc_web`. Мінімум 0.5 ACU тримає базу готовою до щохвилинного worker. Максимуми 2/4 ACU залишають різний запас для dev/prod. Відсутність reader обмежує можливості failover. ACU, CPU та кількість з’єднань треба звіряти перед зміною лімітів.

## ADR 3. Приватний доступ через interface endpoints

Secrets Manager і SES SMTP потребують TCP 443 та 587. Доступ обмежено SG. Dev має 2 endpoint-AZ, prod має 3. У prod лише Secrets Manager має дві AZ. Lambda завантажує образ з ECR і доставляє логи через інфраструктуру сервісу. Endpoints мають погодинну плату, а зовнішні інтеграції потребуватимуть окремого egress.

## ADR 4. Worker через Scheduler

Fargate міг би запускати постійні процеси з меншою затримкою. Для навчального трафіку Scheduler викликає `sendalerts` щохвилини і `sendreports` щогодини. Worker має timeout 45 секунд. PostgreSQL advisory lock серіалізує однотипні виклики. Відсутність heartbeat за три періоди спричиняє alarm. Відновлення доставки після збою залежить від стану Healthchecks у БД.

## ADR 5. Просування одного digest і відкат alias

CI передає один digest з dev у prod. GitHub Environment додає ручне схвалення, OIDC обмежує доступ ролі. Після `migrate` скрипт перемикає alias `live`. Відкат повертає попередню версію web і за потреби образ worker. Щоб він спрацював після міграції, попередня версія має підтримувати поточну схему.
