#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA_DIR="$ROOT_DIR/infra"
DATA_DIR="$ROOT_DIR/data"

# ── Prerequisite check ─────────────────────────────────────────────────────────
echo "[start] Checking prerequisites..."
for cmd in docker tflocal awslocal ssh-keygen; do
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
echo "[4/4] Seeding SSH keys, login profiles, and versioned objects..."
bash "$DATA_DIR/seed_data.sh"

# ── Print credentials ──────────────────────────────────────────────────────────
ALICE_KEY=$( (cd "$INFRA_DIR" && tflocal output -raw alice_access_key_id 2>/dev/null) || echo "")
ALICE_SEC=$( (cd "$INFRA_DIR" && tflocal output -raw alice_secret_access_key 2>/dev/null) || echo "")
CHARLIE_KEY=$( (cd "$INFRA_DIR" && tflocal output -raw charlie_access_key_id 2>/dev/null) || echo "")
CHARLIE_SEC=$( (cd "$INFRA_DIR" && tflocal output -raw charlie_secret_access_key 2>/dev/null) || echo "")
PRIVESC_KEY=$( (cd "$INFRA_DIR" && tflocal output -raw privesc_player_access_key_id 2>/dev/null) || echo "")
PRIVESC_SEC=$( (cd "$INFRA_DIR" && tflocal output -raw privesc_player_secret_access_key 2>/dev/null) || echo "")

echo ""
echo "╔══════════════════════════════════════════════════════════════╗"
echo "  Lab 04 — S3 and IAM Arena"
echo "  Environment is ready."
echo "╠══════════════════════════════════════════════════════════════╣"
echo "  LocalStack  →  http://localhost:4566"
echo "╠══════════════════════════════════════════════════════════════╣"
echo "  Users with access keys:"
echo ""
[ -n "$ALICE_KEY"   ] && echo "  alice          KEY: $ALICE_KEY"
[ -n "$ALICE_SEC"   ] && echo "                 SEC: $ALICE_SEC"
echo ""
[ -n "$CHARLIE_KEY" ] && echo "  charlie        KEY: $CHARLIE_KEY"
[ -n "$CHARLIE_SEC" ] && echo "                 SEC: $CHARLIE_SEC"
echo ""
[ -n "$PRIVESC_KEY" ] && echo "  privesc-player KEY: $PRIVESC_KEY"
[ -n "$PRIVESC_SEC" ] && echo "                 SEC: $PRIVESC_SEC"
echo "╠══════════════════════════════════════════════════════════════╣"
echo "  Follow README.md for CLI command reference."
echo "  Run ./destroy.sh when done."
echo "╚══════════════════════════════════════════════════════════════╝"
