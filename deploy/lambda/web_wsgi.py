"""Bootstrap the Healthchecks WSGI app in the web Lambda."""
import json
import os

import boto3


def load_application():
    response = boto3.client("secretsmanager").get_secret_value(
        SecretId=os.environ["WEB_DATABASE_SECRET_ARN"]
    )
    web = json.loads(response["SecretString"])
    if web["username"] != "hc_web" or not web["password"] or len(web["django_secret_key"]) < 50:
        raise ValueError("Incomplete Healthchecks web credentials")
    os.environ.update(
        DB="postgres",
        DB_USER=web["username"],
        DB_PASSWORD=web["password"],
        DB_SSLMODE="verify-full",
        PGSSLROOTCERT="/opt/healthchecks/rds-us-east-1.crt",
        PGCONNECT_TIMEOUT="5",
        SECRET_KEY=web["django_secret_key"],
    )

    from hc.wsgi import application
    from django.db import connection

    # One read on worker startup, including when the table is still empty.
    with connection.cursor() as cursor:
        cursor.execute(
            "SELECT current_user, current_database(), version, "
            "EXISTS (SELECT 1 FROM public.api_check) FROM pg_stat_ssl "
            "WHERE pid = pg_backend_pid() AND ssl"
        )
        row = cursor.fetchone()
    connection.close()
    if row is None or row[:2] != (web["username"], os.environ["DB_NAME"]):
        raise RuntimeError("Unexpected database, login or TLS state")
    print(json.dumps({"event": "web_db_ready", "user": row[0],
                      "database": row[1], "tls": row[2]}), flush=True)
    return application


application = load_application()
