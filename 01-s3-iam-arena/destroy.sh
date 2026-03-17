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

# ── Empty S3 buckets before Terraform destroy ─────────────────────────────────
echo "[destroy] Emptying S3 buckets..."
if command -v awslocal >/dev/null 2>&1; then
  for bucket in arena-public-docs arena-internal-config arena-archive; do
    awslocal s3 rm "s3://$bucket" --recursive >/dev/null 2>&1 || true
    # Remove all object versions (versioned bucket)
    versions=$(awslocal s3api list-object-versions --bucket "$bucket" \
      --query '[Versions,DeleteMarkers]' --output json 2>/dev/null || echo "[[],[]]")
    echo "$versions" | python3 -c "
import json, sys, subprocess
data = json.load(sys.stdin)
for group in data:
    if not group:
        continue
    for obj in group:
        k = obj.get('Key','')
        v = obj.get('VersionId','')
        if k and v:
            subprocess.run(['awslocal','s3api','delete-object',
                '--bucket','$bucket','--key',k,'--version-id',v],
                capture_output=True)
" 2>/dev/null || true
    echo "          Emptied: $bucket"
  done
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
