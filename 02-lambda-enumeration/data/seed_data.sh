#!/usr/bin/env bash
set -euo pipefail

echo "[seed] Publishing version 2 of payment-processor..."

awslocal lambda update-function-configuration \
  --function-name payment-processor \
  --description "v2 - rate limiting and input validation added" >/dev/null

# Wait for update to complete
sleep 2

awslocal lambda publish-version \
  --function-name payment-processor \
  --description "v2 - rate limiting and input validation added" >/dev/null

echo "[seed]   ✓ Version 2 published for payment-processor"

echo "[seed] Verifying event source mapping..."
MAPPING_COUNT=$(awslocal lambda list-event-source-mappings \
  --function-name audit-logger \
  --query "length(EventSourceMappings)" \
  --output text 2>/dev/null || echo "0")
echo "[seed]   ✓ audit-logger has $MAPPING_COUNT event source mapping(s)"

echo "[seed] Done. Lab 05 ready."
