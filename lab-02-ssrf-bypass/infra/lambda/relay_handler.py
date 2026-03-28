import json
import os
import time
from datetime import datetime, timezone
from urllib.parse import urlparse, unquote_plus

import boto3

APP_ROLE_ARN       = os.environ["APP_ROLE_ARN"]
PUBLIC_BUCKET      = os.environ["PUBLIC_BUCKET"]
PRIVATE_BUCKET     = os.environ["PRIVATE_BUCKET"]
MOCK_IMDS_TOKEN    = os.environ["MOCK_IMDS_TOKEN"]
INTEGRATIONS_TABLE = os.environ["INTEGRATIONS_TABLE"]
DATA_ROLE_ARN      = os.environ.get("DATA_ROLE_ARN", "")

IMDS_HOST = "169.254.169.254"


def _response(status, payload):
    return {
        "statusCode": status,
        "headers": {
            "Content-Type": "application/json",
            "Access-Control-Allow-Origin": "*",
            "Access-Control-Allow-Methods": "GET,POST,PUT,DELETE,OPTIONS",
            "Access-Control-Allow-Headers": "Content-Type,Authorization,X-Relay-Key",
        },
        "body": json.dumps(payload),
    }


def _to_iso(value):
    if isinstance(value, datetime):
        return value.strftime("%Y-%m-%dT%H:%M:%SZ")
    return str(value)


def _sts_clients():
    region = os.environ.get("AWS_REGION", "us-east-1")
    host   = os.environ.get("LOCALSTACK_HOSTNAME", "localhost")
    port   = os.environ.get("EDGE_PORT", "4566")
    seen   = set()
    for ep in [
        f"http://{host}:{port}",
        os.environ.get("AWS_ENDPOINT_URL", "").strip(),
        "http://localstack:4566",
        "http://host.docker.internal:4566",
        "http://localhost:4566",
    ]:
        if not ep or ep in seen:
            continue
        seen.add(ep)
        yield boto3.client("sts", endpoint_url=ep, region_name=region), ep


def _assume_app_role():
    session_name = f"imds-session-{int(time.time())}"
    last_err = "no STS endpoint reachable"
    for sts, ep in _sts_clients():
        try:
            r = sts.assume_role(
                RoleArn=APP_ROLE_ARN,
                RoleSessionName=session_name,
                DurationSeconds=3600,
            )
            c = r["Credentials"]
            return {
                "Code":            "Success",
                "Type":            "AWS-HMAC",
                "LastUpdated":     datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                "AccessKeyId":     c["AccessKeyId"],
                "SecretAccessKey": c["SecretAccessKey"],
                "Token":           c["SessionToken"],
                "Expiration":      _to_iso(c["Expiration"]),
            }
        except Exception as exc:
            last_err = f"{ep}: {exc}"
    return {"Code": "Error", "Message": f"AssumeRole failed: {last_err}"}


def _mock_imds(method, path, relay_headers):
    """Simulate IMDSv2.

    The relay URL-decodes all header values before forwarding them — this
    mirrors the behaviour of flexible server-side request proxies such as
    Confluence's gadget makeRequest() endpoint.

    Consequence for attackers: the IMDSv2 session token returned by the PUT
    step contains base64 characters (+, /, =).  If you pass the raw token as a
    header value through the relay, urllib.parse.unquote() will decode any
    percent-encoded sequences — but a bare '+' is decoded to a space, causing
    a token mismatch.  You must URL-encode the token
    (+ → %2B, / → %2F, = → %3D) before including it in the relay headers
    field, so that after the relay's unquote pass the IMDS receives the
    original token value.
    """
    # The relay decodes header values once — this is the key behaviour
    decoded = {k.lower(): unquote_plus(v) for k, v in relay_headers.items()}

    norm = "/" + path.strip("/")

    # ── IMDSv2 token endpoint (PUT only) ──────────────────────────────────────
    if method == "PUT" and norm == "/latest/api/token":
        ttl = (decoded.get("x-aws-ec2-metadata-token-ttl-seconds") or "").strip()
        if not ttl:
            return {
                "status": 400,
                "body":   "400 Bad Request\nMissing required header: X-aws-ec2-metadata-token-ttl-seconds",
            }
        # Return the mock IMDSv2 session token
        return {"status": 200, "body": MOCK_IMDS_TOKEN}

    # ── All other IMDS paths require a valid token ────────────────────────────
    token = (decoded.get("x-aws-ec2-metadata-token") or "").strip()
    if not token:
        return {
            "status": 401,
            "body": (
                "401 Unauthorized\n"
                "This request requires IMDSv2 token authentication.\n"
                "Obtain a session token first:\n"
                "  PUT http://169.254.169.254/latest/api/token\n"
                "  Header: X-aws-ec2-metadata-token-ttl-seconds: 21600"
            ),
        }

    if token != MOCK_IMDS_TOKEN:
        return {
            "status": 401,
            "body": (
                "401 Unauthorized\n"
                "IMDSv2 token is invalid or has expired.\n"
                "Hint: ensure the token value is correctly URL-encoded when\n"
                "passing it through the relay (+ → %2B, / → %2F, = → %3D)."
            ),
        }

    # ── Metadata paths ────────────────────────────────────────────────────────
    if norm in ("/latest/meta-data", "/latest/meta-data/"):
        return {"status": 200, "body": "ami-id\nhostname\ninstance-id\niam\npublic-ipv4\nlocal-ipv4\n"}

    if norm == "/latest/meta-data/instance-id":
        return {"status": 200, "body": "i-0d4f8a2b1c3e5f7a9"}

    if norm == "/latest/meta-data/public-ipv4":
        return {"status": 200, "body": "10.0.1.42"}

    if norm == "/latest/meta-data/local-ipv4":
        return {"status": 200, "body": "172.31.18.94"}

    if norm == "/latest/meta-data/hostname":
        return {"status": 200, "body": "ip-172-31-18-94.ec2.internal"}

    if norm in ("/latest/meta-data/iam", "/latest/meta-data/iam/"):
        return {"status": 200, "body": "security-credentials/\n"}

    if norm in (
        "/latest/meta-data/iam/security-credentials",
        "/latest/meta-data/iam/security-credentials/",
    ):
        return {"status": 200, "body": "relay-app-role\n"}

    if norm == "/latest/meta-data/iam/security-credentials/relay-app-role":
        return {"status": 200, "body": json.dumps(_assume_app_role(), indent=2)}

    if norm in ("/latest/user-data", "/latest/user-data/"):
        return {
            "status": 200,
            "body": (
                "#!/bin/bash\n"
                "# nexus-relay bootstrap — generated by deployment pipeline\n"
                "set -e\n\n"
                "export NEXUS_ENV=production\n"
                f"export APP_ROLE_ARN={APP_ROLE_ARN}\n"
                f"export DATA_ROLE_ARN={DATA_ROLE_ARN}\n"
                "export INTEGRATIONS_TABLE=relay-integrations\n"
                "export RELAY_API_TIMEOUT=15\n\n"
                "# TODO(ops): rotate data-role trust policy before Q2 cutover\n"
                "# relay-data-role is currently assumable by relay-app-role — track in NEXOPS-4471\n"
            ),
        }

    return {"status": 404, "body": "404 Not Found"}


def _handle_relay(body_str):
    try:
        body = json.loads(body_str or "{}")
    except json.JSONDecodeError:
        return _response(400, {"error": "Invalid JSON body."})

    url     = (body.get("url") or "").strip()
    method  = (body.get("method") or "GET").upper()
    headers = body.get("headers") or {}

    if not url:
        return _response(400, {"error": "url is required."})

    parsed = urlparse(url)
    if parsed.scheme not in ("http", "https"):
        return _response(400, {"error": "Only http and https URLs are accepted."})

    # ── IMDS interception ─────────────────────────────────────────────────────
    if parsed.hostname == IMDS_HOST:
        result = _mock_imds(method, parsed.path, headers)
        return _response(
            200,
            {
                "url":    url,
                "method": method,
                "source": "imds",
                "status": result["status"],
                "body":   result["body"],
            },
        )

    # ── Normal relay response (non-IMDS) ──────────────────────────────────────
    return _response(
        200,
        {
            "url":    url,
            "method": method,
            "source": "external",
            "status": 200,
            "body":   f"[relay] {method} {url} — connection forwarded from integration runtime.",
        },
    )


def _ddb_clients():
    region = os.environ.get("AWS_REGION", "us-east-1")
    host   = os.environ.get("LOCALSTACK_HOSTNAME", "localhost")
    port   = os.environ.get("EDGE_PORT", "4566")
    seen   = set()
    for ep in [
        f"http://{host}:{port}",
        os.environ.get("AWS_ENDPOINT_URL", "").strip(),
        "http://localstack:4566",
        "http://host.docker.internal:4566",
        "http://localhost:4566",
    ]:
        if not ep or ep in seen:
            continue
        seen.add(ep)
        yield boto3.client("dynamodb", endpoint_url=ep, region_name=region), ep


def _handle_integrations():
    for ddb, _ in _ddb_clients():
        try:
            resp  = ddb.scan(TableName=INTEGRATIONS_TABLE)
            items = []
            for raw in resp.get("Items", []):
                items.append({k: list(v.values())[0] for k, v in raw.items()})
            items.sort(key=lambda x: x.get("name", ""))
            return _response(200, {"integrations": items})
        except Exception:
            continue
    return _response(200, {"integrations": []})


def _handle_stats():
    return _response(
        200,
        {
            "relay_requests_today": 347,
            "active_integrations":   12,
            "avg_response_ms":       142,
            "error_rate_pct":        0.8,
        },
    )


def handler(event, _context):
    method = event.get("httpMethod", "")
    path   = event.get("path", "")

    if method == "OPTIONS":
        return _response(200, {"ok": True})

    if path.endswith("/api/relay") and method == "POST":
        return _handle_relay(event.get("body") or "")

    if path.endswith("/api/integrations") and method == "GET":
        return _handle_integrations()

    if path.endswith("/api/stats") and method == "GET":
        return _handle_stats()

    return _response(404, {"error": "Route not found."})
