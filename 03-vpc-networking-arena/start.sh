#!/usr/bin/env bash
set -euo pipefail

# ── Flag parsing ────────────────────────────────────────────────────────────
LOCALSTACK_IMAGE="localstack/localstack:latest"

for arg in "$@"; do
  case "$arg" in
    --with-auth)
      read -rsp "Enter your LocalStack auth token: " LOCALSTACK_AUTH_TOKEN
      echo
      if [ -z "$LOCALSTACK_AUTH_TOKEN" ]; then
        echo "[error] Auth token cannot be empty."
        exit 1
      fi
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

# ── Prerequisite check ─────────────────────────────────────────────────────────
echo "[start] Checking prerequisites..."
for cmd in docker tflocal awslocal; do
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
    echo "[error] Neither 'docker compose' (v2) nor 'docker-compose' (v1) found."
    exit 1
  fi
fi

# ── Start LocalStack ───────────────────────────────────────────────────────────
echo "[1/4] Starting LocalStack..."
$DOCKER_COMPOSE -f "$ROOT_DIR/docker-compose.yml" up -d

echo "      Waiting for LocalStack to be healthy..."
RETRIES=30
until curl -sf http://localhost:4566/_localstack/health >/dev/null 2>&1; do
  RETRIES=$((RETRIES - 1))
  if [ "$RETRIES" -eq 0 ]; then
    echo "[error] LocalStack did not become ready in time."
    exit 1
  fi
  sleep 2
done
echo "      LocalStack is healthy."

# ── Apply Terraform ────────────────────────────────────────────────────────────
echo "[2/4] Initialising Terraform..."
(cd "$INFRA_DIR" && tflocal init -input=false -upgrade -no-color 2>&1 | tail -3)

echo "[3/4] Applying infrastructure..."
(cd "$INFRA_DIR" && tflocal apply -auto-approve -input=false -no-color)

# ── Seed data ─────────────────────────────────────────────────────────────────
echo "[4/4] Seeding and verifying resources..."
bash "$DATA_DIR/seed_data.sh"

# ── Read outputs ──────────────────────────────────────────────────────────────
MAIN_VPC_ID=$(   (cd "$INFRA_DIR" && tflocal output -raw main_vpc_id    2>/dev/null) || echo "")
PARTNER_VPC_ID=$(   (cd "$INFRA_DIR" && tflocal output -raw partner_vpc_id 2>/dev/null) || echo "")

echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "  VPC Networking Arena"
echo "  Environment is ready."
echo "╠══════════════════════════════════════════════════════════════╣"
echo "  LocalStack  →  http://localhost:4566"
echo "╠══════════════════════════════════════════════════════════════╣"
[ -n "$MAIN_VPC_ID"    ] && echo "  Main VPC   →  $MAIN_VPC_ID"
[ -n "$PARTNER_VPC_ID" ] && echo "  Partner VPC →  $PARTNER_VPC_ID"
echo "╠══════════════════════════════════════════════════════════════╣"
echo "  Follow README.md for CLI command reference."
echo "  Run ./destroy.sh when done."
echo "╚══════════════════════════════════════════════════════════════╝"
