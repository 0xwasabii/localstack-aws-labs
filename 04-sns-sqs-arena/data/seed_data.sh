#!/usr/bin/env bash
set -euo pipefail

ENDPOINT="http://localhost:4566"
REGION="us-east-1"

# Helper: awslocal shortcut
AW="awslocal"

echo "[seed] Publishing messages to seed the environment..."

# Get topic ARNs
ORDERS_ARN=$($AW sns list-topics --query "Topics[?contains(TopicArn,'orders')].TopicArn" --output text | tr '\t' '\n' | head -1)
PAYMENTS_ARN=$($AW sns list-topics --query "Topics[?contains(TopicArn,'payments')].TopicArn" --output text | tr '\t' '\n' | head -1)
ALERTS_ARN=$($AW sns list-topics --query "Topics[?contains(TopicArn,'alerts')].TopicArn" --output text | tr '\t' '\n' | head -1)

# Publish 3 order events (fan-out: each goes to orders-processing AND orders-audit)
$AW sns publish --topic-arn "$ORDERS_ARN" \
  --message '{"event":"order-placed","orderId":"ORD-001","customerId":"CUST-42","amount":149.99}' \
  --message-attributes '{"event_type":{"DataType":"String","StringValue":"order-placed"}}' \
  --subject "Order Placed" >/dev/null
echo "[seed]   ✓ Published order-placed (ORD-001)"

$AW sns publish --topic-arn "$ORDERS_ARN" \
  --message '{"event":"order-confirmed","orderId":"ORD-002","customerId":"CUST-17","amount":89.00}' \
  --message-attributes '{"event_type":{"DataType":"String","StringValue":"order-confirmed"}}' \
  --subject "Order Confirmed" >/dev/null
echo "[seed]   ✓ Published order-confirmed (ORD-002)"

$AW sns publish --topic-arn "$ORDERS_ARN" \
  --message '{"event":"order-shipped","orderId":"ORD-003","customerId":"CUST-91","trackingId":"TRK-XYZ"}' \
  --message-attributes '{"event_type":{"DataType":"String","StringValue":"order-shipped"}}' \
  --subject "Order Shipped" >/dev/null
echo "[seed]   ✓ Published order-shipped (ORD-003)"

# Publish 2 payment events
$AW sns publish --topic-arn "$PAYMENTS_ARN" \
  --message '{"event":"payment-received","paymentId":"PAY-001","orderId":"ORD-001","amount":149.99,"method":"card"}' \
  --message-attributes '{"status":{"DataType":"String","StringValue":"success"}}' >/dev/null
echo "[seed]   ✓ Published payment-received (PAY-001)"

$AW sns publish --topic-arn "$PAYMENTS_ARN" \
  --message '{"event":"payment-failed","paymentId":"PAY-002","orderId":"ORD-004","amount":299.00,"reason":"insufficient-funds"}' \
  --message-attributes '{"status":{"DataType":"String","StringValue":"failed"}}' >/dev/null
echo "[seed]   ✓ Published payment-failed (PAY-002)"

# Publish alert with HIGH severity (goes to high-priority-queue via filter)
$AW sns publish --topic-arn "$ALERTS_ARN" \
  --message '{"alert":"database-connection-spike","service":"order-service","threshold":95,"current":98}' \
  --message-attributes '{"severity":{"DataType":"String","StringValue":"HIGH"}}' >/dev/null
echo "[seed]   ✓ Published HIGH severity alert"

# Publish alert with LOW severity (goes to low-priority-queue via filter)
$AW sns publish --topic-arn "$ALERTS_ARN" \
  --message '{"alert":"disk-usage-warning","service":"audit-service","threshold":75,"current":78}' \
  --message-attributes '{"severity":{"DataType":"String","StringValue":"LOW"}}' >/dev/null
echo "[seed]   ✓ Published LOW severity alert"

# Publish alert with CRITICAL severity (goes to high-priority-queue)
$AW sns publish --topic-arn "$ALERTS_ARN" \
  --message '{"alert":"payment-gateway-down","service":"payment-service","impact":"all-transactions-blocked"}' \
  --message-attributes '{"severity":{"DataType":"String","StringValue":"CRITICAL"}}' >/dev/null
echo "[seed]   ✓ Published CRITICAL severity alert"

# Send 2 messages directly to batch-jobs queue (bypasses SNS)
BATCH_URL=$($AW sqs get-queue-url --queue-name fintrust-batch-jobs --query "QueueUrl" --output text)
$AW sqs send-message --queue-url "$BATCH_URL" \
  --message-body '{"job":"generate-monthly-report","month":"2026-02","requestedBy":"system"}' >/dev/null
$AW sqs send-message --queue-url "$BATCH_URL" \
  --message-body '{"job":"data-export","format":"csv","table":"orders","requestedBy":"analytics-team"}' >/dev/null
echo "[seed]   ✓ Sent 2 messages to fintrust-batch-jobs (direct, no SNS)"

# Send 2 FIFO messages
FIFO_URL=$($AW sqs get-queue-url --queue-name fintrust-tasks.fifo --query "QueueUrl" --output text)
$AW sqs send-message --queue-url "$FIFO_URL" \
  --message-body '{"task":"step-1","pipeline":"daily-close","sequence":1}' \
  --message-group-id "daily-close" >/dev/null
$AW sqs send-message --queue-url "$FIFO_URL" \
  --message-body '{"task":"step-2","pipeline":"daily-close","sequence":2}' \
  --message-group-id "daily-close" >/dev/null
echo "[seed]   ✓ Sent 2 ordered messages to fintrust-tasks.fifo"

echo ""
echo "[seed] Environment seeded:"
echo "[seed]   orders-processing-queue : $(awslocal sqs get-queue-attributes --queue-url $($AW sqs get-queue-url --queue-name orders-processing-queue --query QueueUrl --output text) --attribute-names ApproximateNumberOfMessages --query "Attributes.ApproximateNumberOfMessages" --output text) messages"
echo "[seed]   orders-audit-queue      : $(awslocal sqs get-queue-attributes --queue-url $($AW sqs get-queue-url --queue-name orders-audit-queue --query QueueUrl --output text) --attribute-names ApproximateNumberOfMessages --query "Attributes.ApproximateNumberOfMessages" --output text) messages"
echo "[seed]   payments-queue          : $(awslocal sqs get-queue-attributes --queue-url $($AW sqs get-queue-url --queue-name payments-queue --query QueueUrl --output text) --attribute-names ApproximateNumberOfMessages --query "Attributes.ApproximateNumberOfMessages" --output text) messages"
echo "[seed]   high-priority-queue     : $(awslocal sqs get-queue-attributes --queue-url $($AW sqs get-queue-url --queue-name high-priority-queue --query QueueUrl --output text) --attribute-names ApproximateNumberOfMessages --query "Attributes.ApproximateNumberOfMessages" --output text) messages"
echo "[seed]   low-priority-queue      : $(awslocal sqs get-queue-attributes --queue-url $($AW sqs get-queue-url --queue-name low-priority-queue --query QueueUrl --output text) --attribute-names ApproximateNumberOfMessages --query "Attributes.ApproximateNumberOfMessages" --output text) messages"
echo "[seed]   fintrust-batch-jobs     : 2 messages"
echo "[seed]   fintrust-tasks.fifo     : 2 messages"
