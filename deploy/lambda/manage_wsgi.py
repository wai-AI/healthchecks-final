import json
import os

import boto3
import psycopg


def initialize_database():
    secret = boto3.client("secretsmanager").get_secret_value(
        SecretId=os.environ["DB_MASTER_SECRET_ARN"]
    )
    credentials = json.loads(secret["SecretString"])

    with psycopg.connect(
        host=os.environ["DB_HOST"],
        port=5432,
        dbname="postgres",
        user=credentials["username"],
        password=credentials["password"],
        sslmode="verify-full",
        sslrootcert="/opt/healthchecks/rds-us-east-1.crt",
        connect_timeout=10,
        autocommit=True,
    ) as conn:
        tls = conn.execute(
            "SELECT version FROM pg_stat_ssl WHERE pid = pg_backend_pid() AND ssl"
        ).fetchone()
        if tls is None:
            raise RuntimeError("Expected a TLS connection")

        exists = conn.execute(
            "SELECT 1 FROM pg_database WHERE datname = %s", ("healthchecks",)
        ).fetchone()
        created = False
        if exists is None:
            try:
                conn.execute("CREATE DATABASE healthchecks")
                created = True
            except psycopg.errors.DuplicateDatabase:
                pass

    return {"database": "healthchecks", "created": created, "tls": tls[0]}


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

        if event != {"action": "init-db"}:
            status, result = "400 Bad Request", {"error": "Unknown action"}
        else:
            try:
                result = initialize_database()
                status = "200 OK"
            except Exception as exc:
                diagnostic = {
                    "error": type(exc).__name__,
                    "sqlstate": getattr(exc, "sqlstate", None),
                }
                print(json.dumps(diagnostic), flush=True)
                status, result = "500 Internal Server Error", diagnostic
    else:
        status, result = "404 Not Found", {"error": "Unknown route"}

    body = json.dumps(result).encode()
    start_response(status, [
        ("Content-Type", "application/json"),
        ("Content-Length", str(len(body))),
    ])
    return [body]
