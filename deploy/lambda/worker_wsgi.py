"""Run scheduled Healthchecks work in the private Lambda."""
import json
import subprocess
import sys

from web_wsgi import application as healthchecks_application
from django.db import connection


MANAGE_PY = "/opt/healthchecks/manage.py"
LOCKS = {"sendalerts": 642153201, "sendreports": 642153202}


def run_alerts():
    command = [sys.executable, "-u", MANAGE_PY, "sendalerts", "--num-workers", "1"]
    with subprocess.Popen(command) as process:
        try:
            code = process.wait(timeout=15)
        except subprocess.TimeoutExpired:
            process.terminate()
            try:
                code = process.wait(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
                raise RuntimeError("sendalerts did not finish within its shutdown window") from None
        else:
            raise RuntimeError(f"sendalerts stopped early with exit code {code}")

        if code != 0:
            raise RuntimeError(f"sendalerts exit code: {code}")


def run_scheduled_job(action):
    # Keep the session open until the child exits. PostgreSQL releases this
    # lock when the connection closes, including after a worker crash.
    try:
        with connection.cursor() as cursor:
            cursor.execute("SELECT pg_try_advisory_lock(%s)", (LOCKS[action],))
            acquired = cursor.fetchone()[0]
        if not acquired:
            return {"action": action, "status": "already_running"}

        if action == "sendalerts":
            run_alerts()
        else:
            subprocess.run(
                [sys.executable, "-u", MANAGE_PY, "sendreports"],
                timeout=30,
                check=True,
            )
        print(json.dumps({"event": "hc_worker_completed", "action": action}), flush=True)
        return {"action": action, "status": "completed"}
    finally:
        connection.close()


def respond(start_response, status, result):
    body = json.dumps(result).encode()
    start_response(
        status,
        [("Content-Type", "application/json"), ("Content-Length", str(len(body)))],
    )
    return [body]


def application(environ, start_response):
    path, method = environ["PATH_INFO"], environ["REQUEST_METHOD"]
    if path == "/health" and method == "GET":
        return healthchecks_application(environ, start_response)
    if path != "/events" or method != "POST":
        return respond(start_response, "404 Not Found", {"error": "unknown route"})

    try:
        event = json.loads(environ["wsgi.input"].read(1025))
    except ValueError:
        event = None

    for action in LOCKS:
        if event == {"action": action}:
            try:
                result = run_scheduled_job(action)
            except Exception as error:
                print(json.dumps({
                    "event": "hc_worker_failed",
                    "action": action,
                    "error": type(error).__name__,
                }), flush=True)
                return respond(
                    start_response, "500 Internal Server Error", {"error": type(error).__name__}
                )
            return respond(start_response, "200 OK", result)

    return respond(start_response, "400 Bad Request", {"error": "unknown action"})
