#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA_DIR="$ROOT_DIR/infra"
FRONTEND_DIR="$ROOT_DIR/frontend"
DATA_DIR="$ROOT_DIR/data"

# ── Prerequisite check ─────────────────────────────────────────────────────────
echo "[start] Checking prerequisites..."
for cmd in docker tflocal awslocal python3; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "[error] Required tool not found: $cmd"
    echo "        Install it and re-run this script."
    exit 1
  fi
done

DOCKER_COMPOSE="docker compose"
if ! docker compose version >/dev/null 2>&1; then
  if command -v docker-compose >/dev/null 2>&1; then
    DOCKER_COMPOSE="docker-compose"
  else
    echo "[error] Neither 'docker compose' (v2) nor 'docker-compose' (v1) found."
    exit 1
  fi
fi

# ── Start LocalStack ───────────────────────────────────────────────────────────
echo "[1/5] Starting LocalStack..."
if curl -sf http://localhost:4566/_localstack/health >/dev/null 2>&1; then
  echo "      LocalStack already running — skipping start."
else
  $DOCKER_COMPOSE -f "$ROOT_DIR/docker-compose.yml" up -d
  echo "      Waiting for LocalStack to be healthy..."
  RETRIES=30
  until curl -sf http://localhost:4566/_localstack/health >/dev/null 2>&1; do
    RETRIES=$((RETRIES - 1))
    if [ "$RETRIES" -eq 0 ]; then
      echo "[error] LocalStack did not become ready in time."
      echo "        Run: $DOCKER_COMPOSE -f docker-compose.yml logs"
      exit 1
    fi
    sleep 2
  done
fi
echo "      LocalStack is healthy."

# ── Apply Terraform ────────────────────────────────────────────────────────────
echo "[2/5] Initialising Terraform..."
(cd "$INFRA_DIR" && tflocal init -input=false -upgrade -no-color 2>&1 | tail -3)

echo "[3/5] Applying infrastructure..."
(cd "$INFRA_DIR" && tflocal apply -auto-approve -input=false -no-color)

# ── Seed data ─────────────────────────────────────────────────────────────────
echo "[4/5] Seeding data..."
if [ -f "$DATA_DIR/seed_data.sh" ]; then
  bash "$DATA_DIR/seed_data.sh"
else
  echo "      seed_data.sh not found — skipping."
fi

# ── Launch frontend ────────────────────────────────────────────────────────────
echo "[5/5] Starting frontend..."
python3 -m http.server 8080 --directory "$FRONTEND_DIR" >/dev/null 2>&1 &
FRONTEND_PID=$!
echo "      Frontend PID: $FRONTEND_PID"

# ── Gather outputs ─────────────────────────────────────────────────────────────
API_URL=$(cd "$INFRA_DIR" && tflocal output -raw api_base_url 2>/dev/null || echo "")
PUB=$(cd "$INFRA_DIR"    && tflocal output -raw public_bucket 2>/dev/null || echo "lab2-relay-assets")
PRIV=$(cd "$INFRA_DIR"   && tflocal output -raw private_bucket 2>/dev/null || echo "lab2-confidential-data")

# ── Summary ────────────────────────────────────────────────────────────────────
echo ""
echo "╔══════════════════════════════════════════════════════════╗"
echo "  Lab 02 — IMDSv2 SSRF Bypass"
echo "  Environment is ready."
echo "╠══════════════════════════════════════════════════════════╣"
echo "  Frontend   →  http://localhost:8080"
[ -n "$API_URL" ] && echo "  API URL    →  $API_URL"
echo "  LocalStack →  http://localhost:4566"
echo "  Public S3  →  s3://$PUB"
echo "  Private S3 →  s3://$PRIV"
echo "╠══════════════════════════════════════════════════════════╣"
echo "  1. Open http://localhost:8080"
echo "  2. Go to Settings (⚙) and paste the API URL shown above"
echo "  3. Follow README.md to start the attack"
echo "╠══════════════════════════════════════════════════════════╣"
echo "  Run ./destroy.sh when finished."
echo "╚══════════════════════════════════════════════════════════╝"
