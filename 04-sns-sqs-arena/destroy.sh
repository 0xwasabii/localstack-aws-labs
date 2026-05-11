#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA_DIR="$ROOT_DIR/infra"

# Stop the visualization server
echo "[destroy] Stopping visualization server..."
lsof -ti:8080 | xargs kill -9 2>/dev/null || true

DOCKER_COMPOSE="docker compose"
if ! docker compose version >/dev/null 2>&1; then
  command -v docker-compose >/dev/null 2>&1 && DOCKER_COMPOSE="docker-compose" || DOCKER_COMPOSE=""
fi

# Purge SQS queues before Terraform destroy
echo "[destroy] Purging SQS queues..."
if command -v awslocal >/dev/null 2>&1; then
  for q in orders-processing-queue orders-audit-queue payments-queue \
            high-priority-queue low-priority-queue orders-dlq payments-dlq \
            fintrust-batch-jobs "fintrust-tasks.fifo"; do
    url=$(awslocal sqs get-queue-url --queue-name "$q" --query "QueueUrl" --output text 2>/dev/null || true)
    [ -n "$url" ] && awslocal sqs purge-queue --queue-url "$url" 2>/dev/null && echo "          Purged: $q" || true
  done
fi

echo "[destroy] Destroying Terraform resources..."
[ -d "$INFRA_DIR" ] && command -v tflocal >/dev/null 2>&1 && \
  (cd "$INFRA_DIR" && tflocal destroy -auto-approve -no-color || true)

[ -n "$DOCKER_COMPOSE" ] && echo "[destroy] Stopping LocalStack..." && \
  $DOCKER_COMPOSE -f "$ROOT_DIR/docker-compose.yml" down --volumes 2>/dev/null || true

echo ""
echo "[destroy] Done."
