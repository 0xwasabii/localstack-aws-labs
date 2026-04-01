#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA_DIR="$ROOT_DIR/infra"

DOCKER_COMPOSE="docker compose"
if ! docker compose version >/dev/null 2>&1; then
  if command -v docker-compose >/dev/null 2>&1; then
    DOCKER_COMPOSE="docker-compose"
  else
    echo "[warn] docker compose not found — LocalStack will not be stopped automatically."
    DOCKER_COMPOSE=""
  fi
fi

# ── Clean attack-created resources ────────────────────────────────────────────
echo "[destroy] Cleaning attack-created resources..."

if command -v awslocal >/dev/null 2>&1; then
  # Remove Lambda functions created during the attack
  for fn in env-reader privesc-shell; do
    awslocal lambda delete-function --function-name "$fn" >/dev/null 2>&1 && \
      echo "          Removed Lambda: $fn" || true
  done

  # Detach AdministratorAccess from dev-deploy if the exploit completed
  awslocal iam detach-user-policy \
    --user-name dev-deploy \
    --policy-arn arn:aws:iam::aws:policy/AdministratorAccess >/dev/null 2>&1 && \
    echo "          Detached AdministratorAccess from dev-deploy" || true
fi

# ── Terraform destroy ─────────────────────────────────────────────────────────
echo "[destroy] Destroying Terraform resources..."
if [ -d "$INFRA_DIR" ] && command -v tflocal >/dev/null 2>&1; then
  (cd "$INFRA_DIR" && tflocal destroy -auto-approve -no-color || true)
else
  echo "          tflocal or infra/ not found — skipping."
fi

# ── Stop LocalStack ───────────────────────────────────────────────────────────
if [ -n "$DOCKER_COMPOSE" ]; then
  echo "[destroy] Stopping LocalStack..."
  $DOCKER_COMPOSE -f "$ROOT_DIR/docker-compose.yml" down --volumes 2>/dev/null || true
fi

echo ""
echo "[destroy] Done. Lab environment fully removed."
