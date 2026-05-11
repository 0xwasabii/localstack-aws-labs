#!/usr/bin/env bash
set -euo pipefail

LOCALSTACK_IMAGE="localstack/localstack:latest"

for arg in "$@"; do
  case "$arg" in
    --with-auth)
      read -rsp "Enter your LocalStack auth token: " LOCALSTACK_AUTH_TOKEN
      echo
      [ -z "$LOCALSTACK_AUTH_TOKEN" ] && echo "[error] Auth token cannot be empty." && exit 1
      export LOCALSTACK_AUTH_TOKEN
      LOCALSTACK_IMAGE="localstack/localstack-pro:latest"
      ;;
    *)
      echo "[error] Unknown flag: $arg"
      exit 1
      ;;
  esac
done
export LOCALSTACK_IMAGE

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA_DIR="$ROOT_DIR/infra"
DATA_DIR="$ROOT_DIR/data"

echo "[start] Checking prerequisites..."
for cmd in docker tflocal awslocal python3; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[error] Required tool not found: $cmd"
    exit 1
  fi
done

DOCKER_COMPOSE="docker compose"
if ! docker compose version >/dev/null 2>&1; then
  if command -v docker-compose >/dev/null 2>&1; then
    DOCKER_COMPOSE="docker-compose"
  else
    echo "[error] Neither 'docker compose' nor 'docker-compose' found."
    exit 1
  fi
fi

echo "[1/5] Starting LocalStack..."
$DOCKER_COMPOSE -f "$ROOT_DIR/docker-compose.yml" up -d

echo "      Waiting for LocalStack to be healthy..."
RETRIES=30
until curl -sf http://localhost:4566/_localstack/health >/dev/null 2>&1; do
  RETRIES=$((RETRIES - 1))
  [ "$RETRIES" -eq 0 ] && echo "[error] LocalStack did not become ready in time." && exit 1
  sleep 2
done
echo "      LocalStack is healthy."

echo "[2/5] Initialising Terraform..."
(cd "$INFRA_DIR" && tflocal init -input=false -upgrade -no-color 2>&1 | tail -3)

echo "[3/5] Applying infrastructure..."
(cd "$INFRA_DIR" && tflocal apply -auto-approve -input=false -no-color)

echo "[4/5] Seeding messages..."
bash "$DATA_DIR/seed_data.sh"

echo "[5/5] Starting visualization server..."
# Kill any existing server on port 8080
lsof -ti:8080 | xargs kill -9 2>/dev/null || true
python3 "$ROOT_DIR/server.py" &
SERVER_PID=$!
sleep 1

# Confirm server started
if ! kill -0 "$SERVER_PID" 2>/dev/null; then
  echo "[error] Visualization server failed to start."
  exit 1
fi

echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "  SNS/SQS Arena"
echo "  Environment is ready."
echo "╠══════════════════════════════════════════════════════════════╣"
echo "  LocalStack          →  http://localhost:4566"
echo "  Visualization App   →  http://localhost:8080"
echo "╠══════════════════════════════════════════════════════════════╣"
echo "  SNS Topics:   fintrust-orders-topic"
echo "                fintrust-payments-topic"
echo "                fintrust-alerts-topic"
echo "  SQS Queues:   orders-processing-queue  orders-audit-queue"
echo "                payments-queue           high-priority-queue"
echo "                low-priority-queue       fintrust-batch-jobs"
echo "                orders-dlq               payments-dlq"
echo "                fintrust-tasks.fifo"
echo "╠══════════════════════════════════════════════════════════════╣"
echo "  Follow README.md for CLI command reference."
echo "  Run ./destroy.sh when done."
echo "╚══════════════════════════════════════════════════════════════╝"
