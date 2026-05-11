# SNS/SQS Arena

**Theme:** FinTrust Event-Driven Platform · **Services:** SNS, SQS
**Type:** Practice arena — enumeration, publishing, consuming, fan-out, filter policies, DLQs, FIFO

---

## Quick Start

```bash
# Start everything (LocalStack + Terraform infra + seed data + visualization app)
./start.sh

# With LocalStack Pro auth token
./start.sh --with-auth

# Tear everything down when done
./destroy.sh
```

Once running:

| Endpoint | URL |
|---|---|
| LocalStack API | http://localhost:4566 |
| Visualization App | http://localhost:8080 |

The visualization app shows a live topology view of your SNS topics, SQS queues, and subscriptions. It polls for new messages every 2 seconds and displays them in a real-time feed. You can also publish messages directly from the UI.

**Prerequisites:** `docker`, `docker compose`, `tflocal`, `awslocal`, `python3`, `boto3`

```bash
pip install awscli-local terraform-local boto3
```

---

## Environment Map

### SNS Topics

| Name | Type | Subscriptions | Tags |
|---|---|---|---|
| `fintrust-orders-topic` | Standard | 2 | Name=fintrust-orders-topic, Team=platform |
| `fintrust-payments-topic` | Standard | 1 | Team=finance |
| `fintrust-alerts-topic` | Standard | 2 (filtered) | Team=ops |

### SQS Queues

| Name | Type | DLQ | Visibility Timeout | Source Topic |
|---|---|---|---|---|
| `orders-processing-queue` | Standard | `orders-dlq` (maxReceive=3) | 30s | fintrust-orders-topic |
| `orders-audit-queue` | Standard | — | 60s | fintrust-orders-topic |
| `payments-queue` | Standard | `payments-dlq` (maxReceive=5) | 30s | fintrust-payments-topic |
| `high-priority-queue` | Standard | — | 30s | fintrust-alerts-topic |
| `low-priority-queue` | Standard | — | 30s | fintrust-alerts-topic |
| `orders-dlq` | Standard | — | 30s | — (DLQ) |
| `payments-dlq` | Standard | — | 30s | — (DLQ) |
| `fintrust-batch-jobs` | Standard | — | 300s | — (direct) |
| `fintrust-tasks.fifo` | FIFO | — | 30s | — (direct) |

### SNS Subscriptions

| Topic | Queue | Filter Policy |
|---|---|---|
| `fintrust-orders-topic` | `orders-processing-queue` | None (all messages) |
| `fintrust-orders-topic` | `orders-audit-queue` | None (fan-out demo) |
| `fintrust-payments-topic` | `payments-queue` | None (all messages) |
| `fintrust-alerts-topic` | `high-priority-queue` | `{"severity": ["HIGH", "CRITICAL"]}` |
| `fintrust-alerts-topic` | `low-priority-queue` | `{"severity": ["LOW", "MEDIUM"]}` |

### Standalone Queues (not subscribed to any topic)

| Name | Purpose |
|---|---|
| `fintrust-batch-jobs` | Direct SQS sends; batch jobs, report generation, exports |
| `fintrust-tasks.fifo` | Ordered task pipeline; demonstrates FIFO delivery and deduplication |

---

## Part 1: SNS Enumeration

**List all topics:**

```bash
awslocal sns list-topics
```

**Get topic attributes (subscriptions count, ARN, policy):**

```bash
awslocal sns get-topic-attributes \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-orders-topic
```

**List all subscriptions (across all topics):**

```bash
awslocal sns list-subscriptions
```

**List subscriptions for a specific topic:**

```bash
awslocal sns list-subscriptions-by-topic \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-orders-topic
```

**Get subscription attributes (includes filter policy):**

```bash
# First get a subscription ARN from list-subscriptions, then:
awslocal sns get-subscription-attributes \
  --subscription-arn arn:aws:sns:us-east-1:000000000000:fintrust-alerts-topic:XXXXXXXX

# The FilterPolicy attribute will show the routing rule, e.g.:
# {"severity": ["HIGH", "CRITICAL"]}
```

**List tags on a topic:**

```bash
awslocal sns list-tags-for-resource \
  --resource-arn arn:aws:sns:us-east-1:000000000000:fintrust-orders-topic
```

**Get topic ARNs dynamically:**

```bash
# All topics
awslocal sns list-topics --query "Topics[].TopicArn" --output table

# Filter by name fragment
awslocal sns list-topics \
  --query "Topics[?contains(TopicArn,'alerts')].TopicArn" \
  --output text
```

---

## Part 2: SQS Enumeration

**List all queues:**

```bash
awslocal sqs list-queues
```

**Filter queues by prefix:**

```bash
awslocal sqs list-queues --queue-name-prefix orders
awslocal sqs list-queues --queue-name-prefix fintrust
```

**Get the URL for a specific queue:**

```bash
awslocal sqs get-queue-url --queue-name orders-processing-queue
```

**Get all attributes for a queue:**

```bash
awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --attribute-names All
```

**Get specific attributes:**

```bash
# Message count only
awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --attribute-names ApproximateNumberOfMessages

# Visibility timeout
awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --attribute-names VisibilityTimeout

# Redrive (DLQ) policy
awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --attribute-names RedrivePolicy
```

**Parse the redrive policy JSON:**

```bash
awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --attribute-names RedrivePolicy \
  --query "Attributes.RedrivePolicy" \
  --output text | python3 -m json.tool
```

**List queue tags:**

```bash
awslocal sqs list-queue-tags \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue
```

**Find which queues point to a DLQ (reverse lookup):**

```bash
awslocal sqs list-dead-letter-source-queues \
  --queue-url http://localhost:4566/000000000000/orders-dlq
```

**Check if a queue is FIFO:**

```bash
awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/fintrust-tasks.fifo \
  --attribute-names FifoQueue
```

**Approximate message counts for all queues at once:**

```bash
for q in orders-processing-queue orders-audit-queue payments-queue \
          high-priority-queue low-priority-queue fintrust-batch-jobs; do
  url=$(awslocal sqs get-queue-url --queue-name "$q" --query QueueUrl --output text)
  count=$(awslocal sqs get-queue-attributes --queue-url "$url" \
    --attribute-names ApproximateNumberOfMessages \
    --query "Attributes.ApproximateNumberOfMessages" --output text)
  echo "$q: $count messages"
done
```

---

## Part 3: Publishing Messages

**Basic SNS publish:**

```bash
awslocal sns publish \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-orders-topic \
  --message '{"event":"order-placed","orderId":"ORD-999","amount":49.99}'
```

**Publish with message attributes:**

```bash
awslocal sns publish \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-orders-topic \
  --message '{"event":"order-placed","orderId":"ORD-010","amount":75.00}' \
  --message-attributes '{"event_type":{"DataType":"String","StringValue":"order-placed"},"region":{"DataType":"String","StringValue":"eu-west-1"}}' \
  --subject "New Order"
```

**Publish to all three topics:**

```bash
# Orders
awslocal sns publish \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-orders-topic \
  --message '{"event":"order-cancelled","orderId":"ORD-005","reason":"customer-request"}'

# Payments
awslocal sns publish \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-payments-topic \
  --message '{"event":"refund-issued","paymentId":"PAY-010","amount":75.00}'

# Alerts
awslocal sns publish \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-alerts-topic \
  --message '{"alert":"high-latency","service":"checkout","p99_ms":3200}' \
  --message-attributes '{"severity":{"DataType":"String","StringValue":"HIGH"}}'
```

**Fan-out demo — publish once, verify two queues receive it:**

```bash
# 1. Publish to orders topic
awslocal sns publish \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-orders-topic \
  --message '{"event":"order-placed","orderId":"ORD-FANOUT","amount":1.00}'

# 2. Check orders-processing-queue received it
awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --attribute-names ApproximateNumberOfMessages

# 3. Check orders-audit-queue ALSO received it (fan-out)
awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/orders-audit-queue \
  --attribute-names ApproximateNumberOfMessages
```

**Filter policy test — publish HIGH vs LOW alert and verify routing:**

```bash
# HIGH severity → goes to high-priority-queue only
awslocal sns publish \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-alerts-topic \
  --message '{"alert":"cpu-spike","service":"api","value":99}' \
  --message-attributes '{"severity":{"DataType":"String","StringValue":"HIGH"}}'

# LOW severity → goes to low-priority-queue only
awslocal sns publish \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-alerts-topic \
  --message '{"alert":"cache-miss-rate","service":"search","value":12}' \
  --message-attributes '{"severity":{"DataType":"String","StringValue":"LOW"}}'

# MEDIUM severity → goes to low-priority-queue
awslocal sns publish \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-alerts-topic \
  --message '{"alert":"memory-pressure","service":"worker","value":72}' \
  --message-attributes '{"severity":{"DataType":"String","StringValue":"MEDIUM"}}'

# No severity attribute → goes to NEITHER queue (filtered out by both)
awslocal sns publish \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-alerts-topic \
  --message '{"alert":"no-severity-set","service":"mystery"}'
```

**Send directly to an SQS queue (bypassing SNS):**

```bash
awslocal sqs send-message \
  --queue-url http://localhost:4566/000000000000/fintrust-batch-jobs \
  --message-body '{"job":"cleanup-expired-sessions","requestedBy":"cron"}'
```

**Send to FIFO queue with MessageGroupId:**

```bash
awslocal sqs send-message \
  --queue-url http://localhost:4566/000000000000/fintrust-tasks.fifo \
  --message-body '{"task":"step-3","pipeline":"daily-close","sequence":3}' \
  --message-group-id "daily-close"
```

---

## Part 4: Consuming Messages

**Basic receive:**

```bash
awslocal sqs receive-message \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue
```

**Long polling with max messages:**

```bash
awslocal sqs receive-message \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --max-number-of-messages 10 \
  --wait-time-seconds 5
```

**Receive with all attributes and message attributes:**

```bash
awslocal sqs receive-message \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --attribute-names All \
  --message-attribute-names All \
  --max-number-of-messages 10
```

**Parse the SNS envelope — the body is wrapped JSON:**

```bash
# Receive and extract the inner Message from the SNS envelope
awslocal sqs receive-message \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --query "Messages[0].Body" \
  --output text | python3 -c "
import sys, json
envelope = json.load(sys.stdin)
print('Type:', envelope.get('Type'))
print('Subject:', envelope.get('Subject'))
inner = json.loads(envelope.get('Message', '{}'))
print('Inner message:', json.dumps(inner, indent=2))
"
```

**Delete a message after processing:**

```bash
# 1. Receive message and capture receipt handle
RECEIPT=$(awslocal sqs receive-message \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --query "Messages[0].ReceiptHandle" \
  --output text)

# 2. Delete it
awslocal sqs delete-message \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --receipt-handle "$RECEIPT"
```

**Extend visibility timeout for slow processing:**

```bash
RECEIPT=$(awslocal sqs receive-message \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --query "Messages[0].ReceiptHandle" --output text)

# Extend by 60 more seconds
awslocal sqs change-message-visibility \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --receipt-handle "$RECEIPT" \
  --visibility-timeout 60
```

**Drain a queue — receive and delete all messages in a loop:**

```bash
QUEUE_URL="http://localhost:4566/000000000000/orders-processing-queue"
while true; do
  msgs=$(awslocal sqs receive-message \
    --queue-url "$QUEUE_URL" \
    --max-number-of-messages 10 \
    --wait-time-seconds 1 \
    --query "Messages[].[MessageId,ReceiptHandle]" \
    --output text)
  [ -z "$msgs" ] && break
  while IFS=$'\t' read -r msg_id receipt; do
    awslocal sqs delete-message \
      --queue-url "$QUEUE_URL" \
      --receipt-handle "$receipt"
    echo "Deleted: $msg_id"
  done <<< "$msgs"
done
echo "Queue drained."
```

---

## Part 5: Dead Letter Queues

**Check DLQ is initially empty:**

```bash
awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/orders-dlq \
  --attribute-names ApproximateNumberOfMessages
```

**Find which queues use orders-dlq as their DLQ:**

```bash
awslocal sqs list-dead-letter-source-queues \
  --queue-url http://localhost:4566/000000000000/orders-dlq
```

**Inspect the redrive policy of a queue:**

```bash
awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --attribute-names RedrivePolicy \
  --output text | python3 -m json.tool
# Shows: {"deadLetterTargetArn": "...:orders-dlq", "maxReceiveCount": 3}
```

**Manually send a message to the DLQ (simulate a failed message ending up there):**

```bash
awslocal sqs send-message \
  --queue-url http://localhost:4566/000000000000/orders-dlq \
  --message-body '{"event":"order-placed","orderId":"ORD-FAILED","error":"processing-exception","receiveCount":3}'
```

**Check DLQ message count after the manual send:**

```bash
awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/orders-dlq \
  --attribute-names ApproximateNumberOfMessages
```

**Receive from the DLQ to inspect the failed message:**

```bash
awslocal sqs receive-message \
  --queue-url http://localhost:4566/000000000000/orders-dlq \
  --attribute-names All
```

---

## Part 6: FIFO Queue

**Send ordered messages with the same MessageGroupId:**

```bash
FIFO_URL="http://localhost:4566/000000000000/fintrust-tasks.fifo"

awslocal sqs send-message \
  --queue-url "$FIFO_URL" \
  --message-body '{"task":"validate","pipeline":"eod-reconcile","seq":1}' \
  --message-group-id "eod-reconcile"

awslocal sqs send-message \
  --queue-url "$FIFO_URL" \
  --message-body '{"task":"compute","pipeline":"eod-reconcile","seq":2}' \
  --message-group-id "eod-reconcile"

awslocal sqs send-message \
  --queue-url "$FIFO_URL" \
  --message-body '{"task":"publish","pipeline":"eod-reconcile","seq":3}' \
  --message-group-id "eod-reconcile"
```

**Receive them in order:**

```bash
# Messages arrive in send order within the same group
awslocal sqs receive-message \
  --queue-url "$FIFO_URL" \
  --max-number-of-messages 3 \
  --attribute-names All \
  --query "Messages[*].Body" \
  --output text
```

**Deduplication demo — send the same body twice:**

```bash
# content_based_deduplication is enabled on this queue.
# Sending the same message body twice within 5 minutes delivers only one message.
awslocal sqs send-message \
  --queue-url "$FIFO_URL" \
  --message-body '{"task":"dedup-test","value":42}' \
  --message-group-id "dedup-group"

awslocal sqs send-message \
  --queue-url "$FIFO_URL" \
  --message-body '{"task":"dedup-test","value":42}' \
  --message-group-id "dedup-group"

# Check: only 1 message is in the queue, not 2
awslocal sqs get-queue-attributes \
  --queue-url "$FIFO_URL" \
  --attribute-names ApproximateNumberOfMessages
```

**Note:** FIFO queues require:
- Queue name must end in `.fifo`
- `--message-group-id` on every send
- Cannot be subscribed to SNS topics (SNS does not support FIFO SQS endpoints)

---

## Part 7: Create Your Own Resources

**Create a new SNS topic:**

```bash
awslocal sns create-topic --name fintrust-notifications-topic

# Verify
awslocal sns list-topics --query "Topics[?contains(TopicArn,'notifications')]"
```

**Create a new SQS queue:**

```bash
awslocal sqs create-queue --queue-name notifications-queue

awslocal sqs get-queue-url --queue-name notifications-queue
```

**Create a subscription (topic → queue):**

```bash
TOPIC_ARN="arn:aws:sns:us-east-1:000000000000:fintrust-notifications-topic"
QUEUE_ARN=$(awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/notifications-queue \
  --attribute-names QueueArn \
  --query "Attributes.QueueArn" --output text)

awslocal sns subscribe \
  --topic-arn "$TOPIC_ARN" \
  --protocol sqs \
  --notification-endpoint "$QUEUE_ARN"
```

**Set a filter policy on the subscription:**

```bash
SUB_ARN=$(awslocal sns list-subscriptions-by-topic \
  --topic-arn "$TOPIC_ARN" \
  --query "Subscriptions[0].SubscriptionArn" --output text)

awslocal sns set-subscription-attributes \
  --subscription-arn "$SUB_ARN" \
  --attribute-name FilterPolicy \
  --attribute-value '{"channel":["email","sms"]}'
```

**Create a queue with a DLQ (set redrive policy):**

```bash
# First create the DLQ
awslocal sqs create-queue --queue-name my-new-dlq

DLQ_ARN=$(awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/my-new-dlq \
  --attribute-names QueueArn \
  --query "Attributes.QueueArn" --output text)

# Create the main queue with redrive policy inline
awslocal sqs create-queue \
  --queue-name my-new-queue \
  --attributes "{\"RedrivePolicy\":\"{\\\"deadLetterTargetArn\\\":\\\"$DLQ_ARN\\\",\\\"maxReceiveCount\\\":\\\"5\\\"}\"}"
```

---

## Part 8: Modify Existing Resources

**Change an SNS topic delivery retry policy:**

```bash
awslocal sns set-topic-attributes \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-orders-topic \
  --attribute-name DeliveryPolicy \
  --attribute-value '{"http":{"defaultHealthyRetryPolicy":{"minDelayTarget":20,"maxDelayTarget":20,"numRetries":3,"numMaxDelayRetries":0,"numNoDelayRetries":0,"numMinDelayRetries":0,"backoffFunction":"linear"}}}'
```

**Change SQS visibility timeout:**

```bash
awslocal sqs set-queue-attributes \
  --queue-url http://localhost:4566/000000000000/orders-processing-queue \
  --attributes VisibilityTimeout=45
```

**Change SQS message retention period:**

```bash
awslocal sqs set-queue-attributes \
  --queue-url http://localhost:4566/000000000000/fintrust-batch-jobs \
  --attributes MessageRetentionPeriod=604800
```

**Update a subscription filter policy:**

```bash
SUB_ARN=$(awslocal sns list-subscriptions-by-topic \
  --topic-arn arn:aws:sns:us-east-1:000000000000:fintrust-alerts-topic \
  --query "Subscriptions[?contains(Endpoint,'high-priority')].SubscriptionArn" \
  --output text)

awslocal sns set-subscription-attributes \
  --subscription-arn "$SUB_ARN" \
  --attribute-name FilterPolicy \
  --attribute-value '{"severity":["HIGH","CRITICAL","FATAL"]}'
```

**Remove a filter policy (pass everything through):**

```bash
awslocal sns set-subscription-attributes \
  --subscription-arn "$SUB_ARN" \
  --attribute-name FilterPolicy \
  --attribute-value '{}'
```

**Tag an SNS topic:**

```bash
awslocal sns tag-resource \
  --resource-arn arn:aws:sns:us-east-1:000000000000:fintrust-orders-topic \
  --tags Key=Environment,Value=dev Key=Owner,Value=you
```

**Untag an SNS topic:**

```bash
awslocal sns untag-resource \
  --resource-arn arn:aws:sns:us-east-1:000000000000:fintrust-orders-topic \
  --tag-keys Environment
```

**Purge a queue (delete all messages instantly):**

```bash
awslocal sqs purge-queue \
  --queue-url http://localhost:4566/000000000000/fintrust-batch-jobs
```

---

## Quick Reference

### SNS

```bash
# List topics
awslocal sns list-topics

# Create topic
awslocal sns create-topic --name my-topic

# Delete topic
awslocal sns delete-topic --topic-arn <arn>

# Get topic attributes
awslocal sns get-topic-attributes --topic-arn <arn>

# Set topic attribute
awslocal sns set-topic-attributes --topic-arn <arn> --attribute-name <name> --attribute-value <value>

# Publish message
awslocal sns publish --topic-arn <arn> --message '<json>'

# Publish with attributes
awslocal sns publish --topic-arn <arn> --message '<json>' \
  --message-attributes '{"key":{"DataType":"String","StringValue":"val"}}'

# List subscriptions (all)
awslocal sns list-subscriptions

# List subscriptions for topic
awslocal sns list-subscriptions-by-topic --topic-arn <arn>

# Subscribe queue to topic
awslocal sns subscribe --topic-arn <arn> --protocol sqs --notification-endpoint <queue-arn>

# Get subscription attributes (includes filter policy)
awslocal sns get-subscription-attributes --subscription-arn <sub-arn>

# Set filter policy
awslocal sns set-subscription-attributes --subscription-arn <sub-arn> \
  --attribute-name FilterPolicy --attribute-value '{"key":["val1","val2"]}'

# Remove filter policy
awslocal sns set-subscription-attributes --subscription-arn <sub-arn> \
  --attribute-name FilterPolicy --attribute-value '{}'

# Unsubscribe
awslocal sns unsubscribe --subscription-arn <sub-arn>

# Tag resource
awslocal sns tag-resource --resource-arn <arn> --tags Key=K,Value=V

# List tags
awslocal sns list-tags-for-resource --resource-arn <arn>

# Untag resource
awslocal sns untag-resource --resource-arn <arn> --tag-keys K1 K2
```

### SQS

```bash
# List queues
awslocal sqs list-queues

# List with prefix filter
awslocal sqs list-queues --queue-name-prefix orders

# Create queue
awslocal sqs create-queue --queue-name my-queue

# Create FIFO queue
awslocal sqs create-queue --queue-name my-queue.fifo \
  --attributes FifoQueue=true,ContentBasedDeduplication=true

# Delete queue
awslocal sqs delete-queue --queue-url <url>

# Get queue URL
awslocal sqs get-queue-url --queue-name my-queue

# Get queue attributes (all)
awslocal sqs get-queue-attributes --queue-url <url> --attribute-names All

# Set queue attributes
awslocal sqs set-queue-attributes --queue-url <url> --attributes VisibilityTimeout=60

# Send message
awslocal sqs send-message --queue-url <url> --message-body '<json>'

# Send to FIFO queue
awslocal sqs send-message --queue-url <url> --message-body '<json>' --message-group-id <group>

# Receive messages
awslocal sqs receive-message --queue-url <url>

# Receive with long poll and max messages
awslocal sqs receive-message --queue-url <url> \
  --max-number-of-messages 10 --wait-time-seconds 5

# Receive with all attributes
awslocal sqs receive-message --queue-url <url> \
  --attribute-names All --message-attribute-names All

# Delete message
awslocal sqs delete-message --queue-url <url> --receipt-handle <handle>

# Change message visibility
awslocal sqs change-message-visibility --queue-url <url> \
  --receipt-handle <handle> --visibility-timeout <seconds>

# Purge queue
awslocal sqs purge-queue --queue-url <url>

# List DLQ source queues
awslocal sqs list-dead-letter-source-queues --queue-url <dlq-url>

# Tag queue
awslocal sqs tag-queue --queue-url <url> --tags Key=K,Value=V

# List queue tags
awslocal sqs list-queue-tags --queue-url <url>

# Untag queue
awslocal sqs untag-queue --queue-url <url> --tag-keys K1 K2
```

### Useful one-liners

```bash
# Get ARN for a topic by name fragment
awslocal sns list-topics \
  --query "Topics[?contains(TopicArn,'orders')].TopicArn" --output text

# Get ARN for a queue
awslocal sqs get-queue-attributes \
  --queue-url $(awslocal sqs get-queue-url --queue-name orders-processing-queue --query QueueUrl --output text) \
  --attribute-names QueueArn --query "Attributes.QueueArn" --output text

# Message count for all queues (loop)
awslocal sqs list-queues --query "QueueUrls[]" --output text | tr '\t' '\n' | while read url; do
  name=$(basename "$url")
  count=$(awslocal sqs get-queue-attributes --queue-url "$url" \
    --attribute-names ApproximateNumberOfMessages \
    --query "Attributes.ApproximateNumberOfMessages" --output text)
  printf "%-40s %s messages\n" "$name" "$count"
done

# Find all filter policies across all subscriptions
awslocal sns list-subscriptions --query "Subscriptions[*].[TopicArn,Endpoint,SubscriptionArn]" \
  --output text | while IFS=$'\t' read -r topic endpoint sub_arn; do
    fp=$(awslocal sns get-subscription-attributes --subscription-arn "$sub_arn" \
      --query "Attributes.FilterPolicy" --output text 2>/dev/null || true)
    [ -n "$fp" ] && echo "$(basename $topic) → $(basename $endpoint): $fp"
done
```
