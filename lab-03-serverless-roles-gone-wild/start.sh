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

# ── Prerequisite check ─────────────────────────────────────────────────────────
echo "[start] Checking prerequisites..."
for cmd in docker tflocal awslocal; do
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
echo "[1/3] Starting LocalStack..."
$DOCKER_COMPOSE -f "$ROOT_DIR/docker-compose.yml" up -d

echo "      Waiting for LocalStack to be healthy..."
RETRIES=30
until curl -sf http://localhost:4566/_localstack/health >/dev/null 2>&1; do
  RETRIES=$((RETRIES - 1))
  if [ "$RETRIES" -eq 0 ]; then
    echo "[error] LocalStack did not become ready in time."
    echo "        Check: $DOCKER_COMPOSE logs"
    exit 1
  fi
  sleep 2
done
echo "      LocalStack is healthy."

# ── Apply Terraform ────────────────────────────────────────────────────────────
echo "[2/3] Initialising Terraform..."
(cd "$INFRA_DIR" && tflocal init -input=false -upgrade -no-color 2>&1 | tail -3)

echo "[3/3] Applying infrastructure..."
(cd "$INFRA_DIR" && tflocal apply -auto-approve -input=false -no-color)

# ── Print attacker credentials ─────────────────────────────────────────────────
ACCESS_KEY=$( (cd "$INFRA_DIR" && tflocal output -raw access_key_id 2>/dev/null) || echo "")
SECRET_KEY=$( (cd "$INFRA_DIR" && tflocal output -raw secret_access_key 2>/dev/null) || echo "")

echo ""
echo "╔══════════════════════════════════════════════════════╗"
echo "  Lab 03 — Serverless Roles Gone Wild"
echo "  Environment is ready."
echo "╠══════════════════════════════════════════════════════╣"
echo "  LocalStack     →  http://localhost:4566"
echo "╠══════════════════════════════════════════════════════╣"
echo "  Starting user  →  dev-deploy"
[ -n "$ACCESS_KEY" ] && echo "  Access Key ID  →  $ACCESS_KEY"
[ -n "$SECRET_KEY" ] && echo "  Secret Key     →  $SECRET_KEY"
echo "╠══════════════════════════════════════════════════════╣"
echo "  Follow README.md to start the attack."
echo "  Run ./destroy.sh when done."
echo "╚══════════════════════════════════════════════════════╝"
