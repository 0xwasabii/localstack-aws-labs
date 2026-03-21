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

# ── Stop frontend ──────────────────────────────────────────────────────────────
echo "[destroy] Stopping frontend server..."
pkill -f "python3 -m http.server 8080" 2>/dev/null && echo "          Stopped." || echo "          Not running."

# ── Clean attack-created resources ────────────────────────────────────────────
echo "[destroy] Cleaning attack-created resources..."

if command -v awslocal >/dev/null 2>&1; then
  # Remove attack-created Lambda function
  awslocal lambda delete-function --function-name admin-shell >/dev/null 2>&1 && \
    echo "          Removed Lambda: admin-shell" || true

  # Remove attack-created IAM user backup-admin and its keys/policies
  if awslocal iam get-user --user-name backup-admin >/dev/null 2>&1; then
    for key_id in $(awslocal iam list-access-keys --user-name backup-admin \
        --query 'AccessKeyMetadata[].AccessKeyId' --output text 2>/dev/null || true); do
      [ -z "$key_id" ] || [ "$key_id" = "None" ] && continue
      awslocal iam delete-access-key --user-name backup-admin --access-key-id "$key_id" >/dev/null || true
    done
    for policy_arn in $(awslocal iam list-attached-user-policies --user-name backup-admin \
        --query 'AttachedPolicies[].PolicyArn' --output text 2>/dev/null || true); do
      [ -z "$policy_arn" ] || [ "$policy_arn" = "None" ] && continue
      awslocal iam detach-user-policy --user-name backup-admin --policy-arn "$policy_arn" >/dev/null || true
    done
    for policy_name in $(awslocal iam list-user-policies --user-name backup-admin \
        --query 'PolicyNames[]' --output text 2>/dev/null || true); do
      [ -z "$policy_name" ] || [ "$policy_name" = "None" ] && continue
      awslocal iam delete-user-policy --user-name backup-admin --policy-name "$policy_name" >/dev/null || true
    done
    awslocal iam delete-user --user-name backup-admin >/dev/null 2>&1 || true
    echo "          Removed IAM user: backup-admin"
  fi

  # Empty all S3 buckets (Terraform destroy requires empty buckets)
  echo "[destroy] Emptying S3 buckets..."
  for bucket in $(awslocal s3api list-buckets --query 'Buckets[].Name' --output text 2>/dev/null | tr '\t' '\n' || true); do
    [ -z "$bucket" ] && continue
    awslocal s3api list-objects-v2 --bucket "$bucket" \
        --query 'Contents[].Key' --output text 2>/dev/null \
      | tr '\t' '\n' \
      | while IFS= read -r key; do
          [ -z "$key" ] || [ "$key" = "None" ] && continue
          awslocal s3api delete-object --bucket "$bucket" --key "$key" >/dev/null || true
        done
    awslocal s3api list-object-versions --bucket "$bucket" \
        --query 'Versions[].[Key,VersionId]' --output text 2>/dev/null \
      | while read -r key vid; do
          [ -z "${key:-}" ] || [ -z "${vid:-}" ] || [ "$key" = "None" ] && continue
          awslocal s3api delete-object --bucket "$bucket" --key "$key" --version-id "$vid" >/dev/null || true
        done
    awslocal s3api list-object-versions --bucket "$bucket" \
        --query 'DeleteMarkers[].[Key,VersionId]' --output text 2>/dev/null \
      | while read -r key vid; do
          [ -z "${key:-}" ] || [ -z "${vid:-}" ] || [ "$key" = "None" ] && continue
          awslocal s3api delete-object --bucket "$bucket" --key "$key" --version-id "$vid" >/dev/null || true
        done
    echo "          Emptied: $bucket"
  done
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
