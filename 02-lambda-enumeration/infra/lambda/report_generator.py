import json
import os


def handler(event, context):
    fmt = os.getenv("REPORT_FORMAT", "json")
    bucket = os.getenv("OUTPUT_BUCKET", "unset")
    return {
        "statusCode": 200,
        "body": json.dumps({
            "report_format": fmt,
            "output_bucket": bucket,
            "status": "generated",
            "requested_by": event.get("user", "anonymous"),
        }),
    }
