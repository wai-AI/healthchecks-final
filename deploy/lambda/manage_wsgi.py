"""Private WSGI handler for the Healthchecks management Lambda."""

import json
import os
import subprocess
import sys
from pathlib import Path

import boto3
import psycopg

DATABASE = "healthchecks"
RDS_CA = "/opt/healthchecks/rds-us-east-1.crt"


def database_credentials():
    secret = boto3.client("secretsmanager").get_secret_value(
        SecretId=os.environ["DB_MASTER_SECRET_ARN"]
    )
    return json.loads(secret["SecretString"])


def initialize_database():
    credentials = database_credentials()
    with psycopg.connect(
        host=os.environ["DB_HOST"],
        port=5432,
        dbname="postgres",
        user=credentials["username"],
        password=credentials["password"],
        sslmode="verify-full",
        sslrootcert=RDS_CA,
        connect_timeout=10,
        autocommit=True,
    ) as conn:
        tls = conn.execute(
            "SELECT version FROM pg_stat_ssl WHERE pid = pg_backend_pid() AND ssl"
        ).fetchone()
        if tls is None:
            raise RuntimeError("Expected a TLS connection")
        exists = conn.execute(
            "SELECT 1 FROM pg_database WHERE datname = %s", (DATABASE,)
        ).fetchone()
        created = False
        if exists is None:
            try:
                conn.execute("CREATE DATABASE healthchecks")
                created = True
            except psycopg.errors.DuplicateDatabase:
                pass
    return {"database": DATABASE, "created": created, "tls": tls[0]}


def migrate_database():
    # Executed in a fresh Python process on each invocation so Django always
    # uses the current credentials, including after an RDS password rotation.
    credentials = database_credentials()
    os.environ.update(
        DJANGO_SETTINGS_MODULE="hc.settings",
        DB="postgres",
        DB_NAME=DATABASE,
        DB_PORT="5432",
        DB_USER=credentials["username"],
        DB_PASSWORD=credentials["password"],
        DB_SSLMODE="verify-full",
        PGSSLROOTCERT=RDS_CA,
        PGCONNECT_TIMEOUT="10",
    )

    import django

    django.setup()
    from django.core.management import call_command
    from django.db import connection

    if connection.vendor != "postgresql":
        raise RuntimeError("Expected Django to use PostgreSQL")
    with connection.cursor() as cursor:
        cursor.execute(
            "SELECT current_database(), version FROM pg_stat_ssl "
            "WHERE pid = pg_backend_pid() AND ssl"
        )
        row = cursor.fetchone()
        if row is None or row[0] != DATABASE:
            raise RuntimeError("Unexpected migration database or TLS state")
        cursor.execute(
            "SELECT pg_try_advisory_lock(hashtext(current_database()), "
            "hashtext('healthchecks:migrate'))"
        )
        if not cursor.fetchone()[0]:
            raise RuntimeError("Another migration is running")

    # The session lock is released when this child process exits.
    call_command("migrate", interactive=False)
    call_command("migrate", interactive=False, check_unapplied=True, verbosity=0)


def dispatch(event):
    if event == {"action": "init-db"}:
        return "200 OK", initialize_database()
    if event == {"action": "migrate"}:
        subprocess.run(
            [sys.executable, str(Path(__file__).resolve())],
            check=True,
            timeout=100,
        )
        return "200 OK", {"database": DATABASE, "pending_migrations": 0}
    return "400 Bad Request", {"error": "Unknown action"}


def application(environ, start_response):
    path = environ["PATH_INFO"]
    method = environ["REQUEST_METHOD"]
    if path == "/health" and method == "GET":
        status, result = "200 OK", {"ready": True}
    elif path == "/events" and method == "POST":
        try:
            event = json.loads(environ["wsgi.input"].read(1025))
        except (ValueError, UnicodeDecodeError):
            event = None
        try:
            status, result = dispatch(event)
        except Exception as exc:
            cause = exc.__cause__ or exc
            result = {
                "error": type(exc).__name__,
                "sqlstate": getattr(cause, "sqlstate", None),
            }
            print(json.dumps(result), flush=True)
            status = "500 Internal Server Error"
    else:
        status, result = "404 Not Found", {"error": "Unknown route"}
    body = json.dumps(result).encode()
    start_response(status, [
        ("Content-Type", "application/json"),
        ("Content-Length", str(len(body))),
    ])
    return [body]


if __name__ == "__main__":
    migrate_database()
