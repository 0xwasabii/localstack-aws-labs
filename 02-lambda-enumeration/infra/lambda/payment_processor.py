import json
import os


def handler(event, context):
    env = os.getenv("ENVIRONMENT", "unknown")
    api_key = os.getenv("PAYMENT_API_KEY", "")
    return {
        "statusCode": 200,
        "body": json.dumps({
            "message": "Payment processed",
            "environment": env,
            "transaction_id": event.get("transaction_id", "tx-000"),
            "api_key_set": bool(api_key),
        }),
    }
