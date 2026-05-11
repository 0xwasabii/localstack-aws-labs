#!/usr/bin/env python3
"""
SNS/SQS Arena - Visualization Server
Serves the frontend and provides API endpoints backed by LocalStack.
"""

import json
import os
import sys
import threading
import time
import traceback
from http.server import HTTPServer, SimpleHTTPRequestHandler
from urllib.parse import urlparse, parse_qs

import boto3
from botocore.exceptions import ClientError

# ── AWS clients ──────────────────────────────────────────────────────────────

ENDPOINT = "http://localhost:4566"
AWS_KWARGS = dict(
    endpoint_url=ENDPOINT,
    aws_access_key_id="test",
    aws_secret_access_key="test",
    region_name="us-east-1",
)

sns_client = boto3.client("sns", **AWS_KWARGS)
sqs_client = boto3.client("sqs", **AWS_KWARGS)

# ── Message cache ────────────────────────────────────────────────────────────

seen_ids = set()
message_log = []   # newest first, max 500
log_lock = threading.Lock()
MAX_LOG = 500

# ── Background poller ────────────────────────────────────────────────────────

def _parse_body(raw_body):
    """If the body is an SNS envelope, unwrap the inner Message."""
    try:
        outer = json.loads(raw_body)
        if isinstance(outer, dict) and outer.get("Type") == "Notification":
            inner = outer.get("Message", raw_body)
            subject = outer.get("Subject")
            return inner, subject
    except (json.JSONDecodeError, TypeError):
        pass
    return raw_body, None


def _poll_queue(queue_url, queue_name):
    """Peek at messages in a queue (receive then immediately restore visibility)."""
    try:
        resp = sqs_client.receive_message(
            QueueUrl=queue_url,
            MaxNumberOfMessages=10,
            VisibilityTimeout=1,
            WaitTimeSeconds=0,
            AttributeNames=["All"],
            MessageAttributeNames=["All"],
        )
    except ClientError:
        return

    messages = resp.get("Messages", [])
    new_entries = []

    for msg in messages:
        msg_id = msg["MessageId"]

        # Restore visibility immediately so the message stays available
        try:
            sqs_client.change_message_visibility(
                QueueUrl=queue_url,
                ReceiptHandle=msg["ReceiptHandle"],
                VisibilityTimeout=0,
            )
        except ClientError:
            pass

        with log_lock:
            if msg_id in seen_ids:
                continue
            seen_ids.add(msg_id)

        raw_body = msg.get("Body", "")
        display_body, subject = _parse_body(raw_body)

        # Collect message attributes
        attrs = {}
        for k, v in msg.get("MessageAttributes", {}).items():
            attrs[k] = v.get("StringValue", v.get("BinaryValue", ""))

        entry = {
            "id": msg_id,
            "queue": queue_name,
            "body": display_body,
            "raw_body": raw_body,
            "subject": subject,
            "timestamp_ms": int(time.time() * 1000),
            "attributes": attrs,
        }
        new_entries.append(entry)

    if new_entries:
        with log_lock:
            # Prepend newest first
            for e in new_entries:
                message_log.insert(0, e)
            # Trim to max
            del message_log[MAX_LOG:]


def _get_all_queue_urls():
    """Return list of (url, name) for every SQS queue."""
    urls = []
    try:
        paginator = sqs_client.get_paginator("list_queues")
        for page in paginator.paginate():
            for url in page.get("QueueUrls", []):
                name = url.rstrip("/").split("/")[-1]
                urls.append((url, name))
    except ClientError:
        pass
    return urls


def poll_loop():
    """Background thread: poll all queues every 2 seconds."""
    while True:
        try:
            queues = _get_all_queue_urls()
            for url, name in queues:
                _poll_queue(url, name)
        except Exception:
            pass
        time.sleep(2)


# ── Topology helpers ─────────────────────────────────────────────────────────

def get_topology():
    topics = []
    queues = []
    subscriptions = []

    # --- Topics ---
    try:
        paginator = sns_client.get_paginator("list_topics")
        for page in paginator.paginate():
            for t in page.get("Topics", []):
                arn = t["TopicArn"]
                name = arn.split(":")[-1]
                topics.append({"arn": arn, "name": name, "subscriptions": []})
    except ClientError:
        pass

    # --- Subscriptions ---
    topic_subs = {}  # arn -> list of sub dicts
    try:
        paginator = sns_client.get_paginator("list_subscriptions")
        for page in paginator.paginate():
            for sub in page.get("Subscriptions", []):
                topic_arn = sub.get("TopicArn", "")
                endpoint = sub.get("Endpoint", "")
                sub_arn = sub.get("SubscriptionArn", "")
                queue_name = endpoint.split(":")[-1] if endpoint else ""

                filter_policy = None
                if sub_arn and sub_arn != "PendingConfirmation":
                    try:
                        attrs = sns_client.get_subscription_attributes(
                            SubscriptionArn=sub_arn
                        )
                        fp_str = attrs.get("Attributes", {}).get("FilterPolicy")
                        if fp_str:
                            filter_policy = json.loads(fp_str)
                    except (ClientError, json.JSONDecodeError):
                        pass

                topic_name = topic_arn.split(":")[-1] if topic_arn else ""
                sub_entry = {
                    "topic_name": topic_name,
                    "topic_arn": topic_arn,
                    "queue_name": queue_name,
                    "endpoint": endpoint,
                    "filter_policy": filter_policy,
                    "subscription_arn": sub_arn,
                    "protocol": sub.get("Protocol", ""),
                }
                subscriptions.append(sub_entry)

                if topic_arn not in topic_subs:
                    topic_subs[topic_arn] = []
                topic_subs[topic_arn].append(sub_entry)
    except ClientError:
        pass

    # Attach subscriptions to topics
    for t in topics:
        t["subscriptions"] = topic_subs.get(t["arn"], [])

    # --- Queues ---
    # Build set of queue ARNs that are DLQ targets
    dlq_arns = set()
    # Build map of queue_name -> dlq_name
    queue_to_dlq = {}

    all_queue_urls = _get_all_queue_urls()

    queue_arns = {}  # url -> arn
    queue_attrs_cache = {}

    for url, name in all_queue_urls:
        try:
            attr_resp = sqs_client.get_queue_attributes(
                QueueUrl=url,
                AttributeNames=["All"],
            )
            attrs = attr_resp.get("Attributes", {})
            queue_attrs_cache[url] = attrs
            arn = attrs.get("QueueArn", "")
            queue_arns[url] = arn

            redrive_raw = attrs.get("RedrivePolicy")
            if redrive_raw:
                redrive = json.loads(redrive_raw)
                dlq_arn = redrive.get("deadLetterTargetArn", "")
                dlq_arns.add(dlq_arn)
                dlq_name = dlq_arn.split(":")[-1] if dlq_arn else ""
                queue_to_dlq[name] = dlq_name
        except (ClientError, json.JSONDecodeError):
            queue_attrs_cache[url] = {}

    for url, name in all_queue_urls:
        attrs = queue_attrs_cache.get(url, {})
        arn = queue_arns.get(url, "")
        msg_count = int(attrs.get("ApproximateNumberOfMessages", 0))
        in_flight = int(attrs.get("ApproximateNumberOfMessagesNotVisible", 0))
        is_fifo = attrs.get("FifoQueue", "false").lower() == "true"
        is_dlq = arn in dlq_arns
        has_dlq = name in queue_to_dlq
        dlq_name = queue_to_dlq.get(name)

        queues.append({
            "name": name,
            "url": url,
            "arn": arn,
            "messages": msg_count,
            "in_flight": in_flight,
            "has_dlq": has_dlq,
            "dlq_name": dlq_name,
            "is_dlq": is_dlq,
            "fifo": is_fifo,
        })

    return {
        "topics": topics,
        "queues": queues,
        "subscriptions": subscriptions,
    }


# ── HTTP handler ─────────────────────────────────────────────────────────────

class ArenaHandler(SimpleHTTPRequestHandler):

    def log_message(self, fmt, *args):
        # Suppress default request logging
        pass

    def _send_json(self, data, status=200):
        body = json.dumps(data, default=str).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Access-Control-Allow-Origin", "*")
        self.end_headers()
        self.wfile.write(body)

    def _send_error(self, message, status=400):
        self._send_json({"error": message}, status=status)

    def _read_body(self):
        length = int(self.headers.get("Content-Length", 0))
        if length == 0:
            return {}
        raw = self.rfile.read(length)
        try:
            return json.loads(raw)
        except json.JSONDecodeError:
            return {}

    def do_OPTIONS(self):
        self.send_response(204)
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
        self.send_header("Access-Control-Allow-Headers", "Content-Type")
        self.end_headers()

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path
        qs = parse_qs(parsed.query)

        if path == "/api/topology":
            try:
                data = get_topology()
                self._send_json(data)
            except Exception as e:
                self._send_error(str(e), 500)

        elif path == "/api/messages":
            queue_filter = qs.get("queue", [None])[0]
            with log_lock:
                if queue_filter:
                    result = [m for m in message_log if m["queue"] == queue_filter]
                else:
                    result = list(message_log)
            self._send_json(result[:50])

        else:
            # Serve static files from frontend/
            super().do_GET()

    def do_POST(self):
        parsed = urlparse(self.path)
        path = parsed.path

        if path == "/api/publish":
            body = self._read_body()
            topic_arn = body.get("topic_arn", "").strip()
            message = body.get("message", "").strip()
            raw_attrs = body.get("attributes", {})

            if not topic_arn:
                self._send_error("topic_arn is required")
                return
            if not message:
                self._send_error("message is required")
                return

            # Build MessageAttributes
            msg_attrs = {}
            for k, v in raw_attrs.items():
                if k and v is not None:
                    msg_attrs[k] = {"DataType": "String", "StringValue": str(v)}

            try:
                kwargs = dict(TopicArn=topic_arn, Message=message)
                if msg_attrs:
                    kwargs["MessageAttributes"] = msg_attrs
                resp = sns_client.publish(**kwargs)
                self._send_json({
                    "status": "ok",
                    "message_id": resp.get("MessageId"),
                })
            except ClientError as e:
                self._send_error(str(e), 500)

        elif path == "/api/send":
            body = self._read_body()
            queue_name = body.get("queue_name", "").strip()
            message = body.get("message", "").strip()
            raw_attrs = body.get("attributes", {})
            group_id = body.get("group_id", "").strip() or None

            if not queue_name:
                self._send_error("queue_name is required")
                return
            if not message:
                self._send_error("message is required")
                return

            try:
                url_resp = sqs_client.get_queue_url(QueueName=queue_name)
                queue_url = url_resp["QueueUrl"]
            except ClientError as e:
                self._send_error(f"Queue not found: {e}", 404)
                return

            msg_attrs = {}
            for k, v in raw_attrs.items():
                if k and v is not None:
                    msg_attrs[k] = {"DataType": "String", "StringValue": str(v)}

            try:
                kwargs = dict(QueueUrl=queue_url, MessageBody=message)
                if msg_attrs:
                    kwargs["MessageAttributes"] = msg_attrs
                if group_id:
                    kwargs["MessageGroupId"] = group_id
                resp = sqs_client.send_message(**kwargs)
                self._send_json({
                    "status": "ok",
                    "message_id": resp.get("MessageId"),
                })
            except ClientError as e:
                self._send_error(str(e), 500)

        elif path == "/api/purge":
            body = self._read_body()
            queue_name = body.get("queue_name", "").strip()

            if not queue_name:
                self._send_error("queue_name is required")
                return

            try:
                url_resp = sqs_client.get_queue_url(QueueName=queue_name)
                queue_url = url_resp["QueueUrl"]
                sqs_client.purge_queue(QueueUrl=queue_url)

                # Remove cached messages for this queue
                with log_lock:
                    to_remove_ids = [m["id"] for m in message_log if m["queue"] == queue_name]
                    for mid in to_remove_ids:
                        seen_ids.discard(mid)
                    message_log[:] = [m for m in message_log if m["queue"] != queue_name]

                self._send_json({"status": "ok", "purged": queue_name})
            except ClientError as e:
                self._send_error(str(e), 500)

        else:
            self._send_error("Not found", 404)


# ── Entry point ───────────────────────────────────────────────────────────────

def main():
    # Change working directory to the frontend folder so static files are served
    script_dir = os.path.dirname(os.path.abspath(__file__))
    frontend_dir = os.path.join(script_dir, "frontend")
    if os.path.isdir(frontend_dir):
        os.chdir(frontend_dir)
    else:
        print(f"[server] WARNING: frontend/ directory not found at {frontend_dir}")
        os.chdir(script_dir)

    # Start background poll thread
    poller = threading.Thread(target=poll_loop, daemon=True)
    poller.start()

    port = 8080
    server = HTTPServer(("0.0.0.0", port), ArenaHandler)

    print(f"[server] SNS/SQS Arena → http://localhost:{port}")
    print(f"[server] Serving frontend from: {os.getcwd()}")
    print(f"[server] Background poller started (2s interval)")
    print(f"[server] Press Ctrl+C to stop.")

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\n[server] Shutting down.")
        server.server_close()


if __name__ == "__main__":
    main()
