import json
import os


def handler(event, context):
    log_level = os.getenv("LOG_LEVEL", "INFO")
    records = event.get("Records", [])
    for record in records:
        body = record.get("body", "{}")
        print(f"[{log_level}] Audit event: {body}")
    return {"statusCode": 200, "processed": len(records)}
