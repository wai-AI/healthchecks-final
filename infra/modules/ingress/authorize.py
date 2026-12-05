"""Allow origin traffic carrying the distribution's secret header."""
import hashlib
import hmac
import os


def handler(event, context):
    identity = event.get("identitySource", [])
    if not isinstance(identity, list) or len(identity) != 1 or not isinstance(identity[0], str):
        return {"isAuthorized": False}
    digest = hashlib.sha256(identity[0].encode("utf-8")).hexdigest()
    return {"isAuthorized": hmac.compare_digest(digest, os.environ["ORIGIN_KEY_SHA256"])}
