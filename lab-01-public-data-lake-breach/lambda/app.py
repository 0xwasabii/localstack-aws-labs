import base64
import json
import os
import re
import urllib.parse
from datetime import datetime, timezone

import boto3

BUCKET_NAME = os.environ.get("BUCKET_NAME", "reports-data-lake")
s3 = boto3.client("s3")


def cors_headers():
    return {
        "Access-Control-Allow-Origin": "*",
        "Access-Control-Allow-Headers": "Content-Type",
        "Access-Control-Allow-Methods": "GET,POST,OPTIONS",
    }


def response(status_code, body):
    return {
        "statusCode": status_code,
        "headers": {"Content-Type": "application/json", **cors_headers()},
        "body": json.dumps(body, default=str),
    }


def to_snake_case(name):
    interim = re.sub(r"(.)([A-Z][a-z]+)", r"\1_\2", name)
    return re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", interim).lower()


def handle_s3_event(event, context):
    for record in event.get("Records", []):
        if record.get("eventSource") != "aws:s3":
            continue

        source_bucket = record["s3"]["bucket"]["name"]
        key = urllib.parse.unquote_plus(record["s3"]["object"]["key"])

        if not key.startswith("uploads/"):
            continue

        filename = key.split("/")[-1]
        metadata_key = f"processed/{filename}-metadata.json"

        metadata = {
            "sourceBucket": source_bucket,
            "sourceKey": key,
            "processedAt": datetime.now(timezone.utc).isoformat(),
            "processedBy": context.invoked_function_arn,
        }

        s3.put_object(
            Bucket=BUCKET_NAME,
            Key=metadata_key,
            Body=json.dumps(metadata).encode("utf-8"),
            ContentType="application/json",
        )

    return {"status": "processed"}


def parse_json_body(event):
    body = event.get("body")
    if not body:
        return {}

    if event.get("isBase64Encoded"):
        body = base64.b64decode(body).decode("utf-8")

    return json.loads(body)


def upload_report(payload):
    filename = payload.get("filename", "unnamed-report.txt")
    content = payload.get("content", "")

    key = f"uploads/{filename}"
    s3.put_object(Bucket=BUCKET_NAME, Key=key, Body=content.encode("utf-8"))
    return response(200, {"message": "Upload complete", "key": key})


def list_objects():
    result = s3.list_objects_v2(Bucket=BUCKET_NAME)
    files = [item["Key"] for item in result.get("Contents", [])]
    return response(200, {"bucket": BUCKET_NAME, "files": files})


def run_iam_test(action, kwargs=None):
    if ":" not in action:
        return response(400, {"error": "Action must be service:Operation format"})

    service, operation = action.split(":", 1)
    try:
        client = boto3.client(service)
        method_name = to_snake_case(operation)
        if not hasattr(client, method_name):
            return response(400, {"error": f"Unsupported operation: {operation}"})
        method_response = getattr(client, method_name)(**(kwargs or {}))
        return response(200, {"action": action, "result": method_response})
    except Exception as exc:
        return response(400, {"error": str(exc), "action": action})


def lambda_handler(event, context):
    if "Records" in event:
        return handle_s3_event(event, context)

    method = event.get("httpMethod", "GET")
    path = event.get("path", "")

    if method == "OPTIONS":
        return response(200, {"ok": True})

    if method == "POST" and path.endswith("/api/upload"):
        payload = parse_json_body(event)
        return upload_report(payload)

    if method == "GET" and path.endswith("/api/files"):
        return list_objects()

    if method == "GET" and path.endswith("/dev/iam-test"):
        params = event.get("queryStringParameters") or {}
        action = params.get("action", "sts:GetCallerIdentity")
        kwargs = {k: v for k, v in params.items() if k != "action"}
        return run_iam_test(action, kwargs)

    return response(404, {"error": "Route not found", "path": path, "method": method})
