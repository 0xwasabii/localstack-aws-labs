#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA_DIR="$ROOT_DIR/infra"

DOCKER_COMPOSE="docker compose"
if ! docker compose version >/dev/null 2>&1; then
  if command -v docker-compose >/dev/null 2>&1; then
    DOCKER_COMPOSE="docker-compose"
  else
    DOCKER_COMPOSE=""
  fi
fi

# ── Terraform destroy ─────────────────────────────────────────────────────────
echo "[destroy] Destroying Terraform resources..."
if [ -d "$INFRA_DIR" ] && command -v tflocal >/dev/null 2>&1; then
  (cd "$INFRA_DIR" && tflocal destroy -auto-approve -no-color || true)
fi

# ── Stop LocalStack ───────────────────────────────────────────────────────────
if [ -n "$DOCKER_COMPOSE" ]; then
  echo "[destroy] Stopping LocalStack..."
  $DOCKER_COMPOSE -f "$ROOT_DIR/docker-compose.yml" down --volumes 2>/dev/null || true
fi

echo ""
echo "[destroy] Done."
