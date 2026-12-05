"""Private WSGI handler for the Healthchecks management Lambda."""

import json
import os
import secrets
import subprocess
import sys
import uuid
from pathlib import Path

import boto3
import psycopg
from psycopg import sql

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


def configure_django():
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


def migrate_database():
    configure_django()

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


def provision_web_user():
    web_role = "hc_web"
    client = boto3.client("secretsmanager")
    arn = os.environ["WEB_DATABASE_SECRET_ARN"]
    options = dict(host=os.environ["DB_HOST"], dbname=DATABASE, port=5432,
                   sslmode="verify-full", sslrootcert=RDS_CA, connect_timeout=10)
    master = database_credentials()
    with psycopg.connect(**options, user=master["username"], password=master["password"]) as db:
        locked = db.execute(
            "SELECT pg_try_advisory_xact_lock(hashtext(current_database()), "
            "hashtext('healthchecks:migrate'))"
        ).fetchone()[0]
        if not locked:
            raise RuntimeError("Database setup already in progress")
        exists = db.execute(
            "SELECT 1 FROM pg_roles WHERE rolname = %s", (web_role,)
        ).fetchone()
        try:
            version = client.get_secret_value(SecretId=arn, VersionStage="AWSCURRENT")
            web = json.loads(version["SecretString"])
        except client.exceptions.ResourceNotFoundException:
            if exists:
                raise RuntimeError("Existing role has no corresponding secret")
            web = {"username": web_role, "password": secrets.token_urlsafe(36),
                   "django_secret_key": secrets.token_urlsafe(64)}
            client.put_secret_value(
                SecretId=arn,
                ClientRequestToken=str(uuid.uuid5(uuid.NAMESPACE_URL, arn + "/bootstrap")),
                SecretString=json.dumps(web),
            )
        if web["username"] != web_role or not web["password"]:
            raise ValueError("Unexpected web database secret format")
        if "django_secret_key" not in web:
            web["django_secret_key"] = secrets.token_urlsafe(64)
            client.put_secret_value(SecretId=arn, SecretString=json.dumps(web))
        if not exists:
            verifier = db.pgconn.encrypt_password(
                web["password"].encode(), web_role.encode(), b"scram-sha-256"
            ).decode("ascii")
            db.execute(sql.SQL("CREATE ROLE hc_web LOGIN PASSWORD {}").format(sql.Literal(verifier)))
        else:
            # Confirm ownership of the existing credentials before granting access.
            with psycopg.connect(**options, user=web_role, password=web["password"]):
                pass

        db.execute("GRANT CONNECT ON DATABASE healthchecks TO hc_web")
        db.execute("GRANT USAGE ON SCHEMA public TO hc_web")
        db.execute("GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO hc_web")
        db.execute("REVOKE INSERT, UPDATE, DELETE ON public.django_migrations FROM hc_web")
        db.execute("GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO hc_web")
        db.execute("ALTER DEFAULT PRIVILEGES IN SCHEMA public "
                   "GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO hc_web")
        db.execute("ALTER DEFAULT PRIVILEGES IN SCHEMA public "
                   "GRANT USAGE, SELECT ON SEQUENCES TO hc_web")

    with psycopg.connect(**options, user=web_role, password=web["password"]) as db:
        user, database, tls = db.execute(
            "SELECT current_user, current_database(), version FROM pg_stat_ssl "
            "WHERE pid = pg_backend_pid() AND ssl"
        ).fetchone()
        db.execute("SELECT 1 FROM public.api_check LIMIT 1")
        can_insert, can_create = db.execute(
            "SELECT has_table_privilege(current_user, 'public.api_check', 'INSERT'), "
            "has_schema_privilege(current_user, 'public', 'CREATE')"
        ).fetchone()
        if not can_insert or can_create:
            raise RuntimeError("Unexpected web database permissions")
    return {"user": user, "database": database, "tls": tls, "verified": True}


def create_demo_user():
    event = json.load(sys.stdin)
    configure_django()

    from django.core.management import call_command

    call_command(
        "createsuperuser",
        f"--email={event['email']}",
        f"--password={event['password']}",
        verbosity=0,
    )


def prune_token_bucket():
    configure_django()

    from django.core.management import call_command

    call_command("prunetokenbucket")


def dispatch(event):
    if event == {"action": "prunetokenbucket"}:
        subprocess.run(
            [sys.executable, str(Path(__file__).resolve()), "prunetokenbucket"],
            check=True,
            timeout=90,
        )
        return "200 OK", {"action": "prunetokenbucket", "status": "completed"}
    if isinstance(event, dict) and event.get("action") == "create-demo-user":
        email = event.get("email")
        password = event.get("password")
        if (
            set(event) != {"action", "email", "password"}
            or not isinstance(email, str)
            or not 3 <= len(email) <= 254
            or not isinstance(password, str)
            or not 16 <= len(password) <= 128
        ):
            return "400 Bad Request", {"error": "Invalid account data"}
        subprocess.run(
            [sys.executable, str(Path(__file__).resolve()), "create-demo-user"],
            input=json.dumps({"email": email, "password": password}),
            text=True,
            capture_output=True,
            check=True,
            timeout=100,
        )
        return "200 OK", {"created": True}
    if event == {"action": "provision-web-user"}:
        return "200 OK", provision_web_user()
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
    if sys.argv[1:] == ["create-demo-user"]:
        create_demo_user()
    elif sys.argv[1:] == ["prunetokenbucket"]:
        prune_token_bucket()
    else:
        migrate_database()
