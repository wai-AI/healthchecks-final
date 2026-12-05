"""Store the first SES SMTP credential in Secrets Manager."""
import argparse
import base64
import hmac
import json
import re
import subprocess
import tempfile
from pathlib import Path


REGION = "us-east-1"
SENDER = "alerts@mail.pavlo-hc.dynv6.net"


def aws_json(*args):
    command = [
        "aws", "--profile", "aws-learning", "--region", REGION,
        "--no-cli-pager", "--output", "json", *args,
    ]
    result = subprocess.run(
        command, capture_output=True, text=True, check=True,
    )
    return json.loads(result.stdout)


def smtp_password(secret_key):
    # SES derives a region-specific SMTP credential from the IAM key.
    signature = ("AWS4" + secret_key).encode()
    for part in ("11111111", REGION, "ses", "aws4_request", "SendRawEmail"):
        signature = hmac.digest(signature, part.encode(), "sha256")
    return base64.b64encode(bytes([4]) + signature).decode("ascii")


def write_credential(secret_arn, credentials):
    # A private file avoids passing the secret on the command line.
    with tempfile.NamedTemporaryFile(
        mode="w", encoding="utf-8", dir="/tmp", prefix="hc-smtp-", delete=False
    ) as temp:
        json.dump(credentials, temp)
        recovery_file = Path(temp.name)

    try:
        aws_json(
            "secretsmanager", "put-secret-value", "--secret-id", secret_arn,
            "--secret-string", f"file://{recovery_file}",
        )
    except subprocess.CalledProcessError as exc:
        # Keep the new credential available for retry if the write fails.
        match = re.search(r"An error occurred \(([\w.-]+)\)", exc.stderr)
        reason = match[1] if match else f"AWS CLI exit {exc.returncode}"
        raise SystemExit(
            f"Secrets Manager write was not confirmed: {reason}. "
            f"Private recovery file (0600): {recovery_file}"
        ) from None
    recovery_file.unlink()


def seed(environment, recover=False):
    user = f"pavlo-hc-{environment}-ses-smtp"
    secret = f"pavlo-hc-{environment}/ses-smtp"
    metadata = aws_json("secretsmanager", "describe-secret", "--secret-id", secret)
    versions = metadata.get("VersionIdsToStages", {})
    if any("AWSCURRENT" in stages for stages in versions.values()):
        print("SMTP secret already has an active version.")
        return
    keys = aws_json("iam", "list-access-keys", "--user-name", user)["AccessKeyMetadata"]
    if versions or (keys and (not recover or len(keys) != 1)):
        raise SystemExit("Check existing secret versions and IAM keys before creating credentials.")

    key = aws_json("iam", "create-access-key", "--user-name", user)["AccessKey"]
    credentials = {
        "username": key["AccessKeyId"],
        "password": smtp_password(key["SecretAccessKey"]),
        "host": f"email-smtp.{REGION}.amazonaws.com",
        "from_email": SENDER,
    }
    write_credential(metadata["ARN"], credentials)
    print("SMTP secret is ready.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("environment", choices=("dev", "prod"))
    parser.add_argument("--recover", action="store_true", help="Recover an empty SMTP secret with one existing key.")
    arguments = parser.parse_args()
    try:
        seed(arguments.environment, arguments.recover)
    except subprocess.CalledProcessError as exc:
        message = exc.stderr.strip() or f"AWS CLI exited with status {exc.returncode}."
        raise SystemExit(message) from None
