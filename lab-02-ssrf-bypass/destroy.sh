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
  # Remove attack-created Lambda functions (e.g., a backdoor function)
  for fn in nexus-backdoor relay-backdoor admin-shell; do
    awslocal lambda delete-function --function-name "$fn" >/dev/null 2>&1 && \
      echo "          Removed Lambda: $fn" || true
  done

  # Detach any policies the attacker attached to relay-app-role
  for policy_arn in \
    "arn:aws:iam::aws:policy/AdministratorAccess" \
    "arn:aws:iam::aws:policy/PowerUserAccess"; do
    awslocal iam detach-role-policy \
      --role-name relay-app-role \
      --policy-arn "$policy_arn" >/dev/null 2>&1 && \
      echo "          Detached $policy_arn from relay-app-role" || true
  done

  # Remove attack-created IAM users
  for username in nexus-backdoor attacker-user relay-admin; do
    if awslocal iam get-user --user-name "$username" >/dev/null 2>&1; then
      for key_id in $(awslocal iam list-access-keys --user-name "$username" \
          --query 'AccessKeyMetadata[].AccessKeyId' --output text 2>/dev/null || true); do
        [ -z "$key_id" ] || [ "$key_id" = "None" ] && continue
        awslocal iam delete-access-key --user-name "$username" --access-key-id "$key_id" >/dev/null || true
      done
      for pol in $(awslocal iam list-attached-user-policies --user-name "$username" \
          --query 'AttachedPolicies[].PolicyArn' --output text 2>/dev/null || true); do
        [ -z "$pol" ] || [ "$pol" = "None" ] && continue
        awslocal iam detach-user-policy --user-name "$username" --policy-arn "$pol" >/dev/null || true
      done
      awslocal iam delete-user --user-name "$username" >/dev/null 2>&1 || true
      echo "          Removed IAM user: $username"
    fi
  done

  # Empty all S3 buckets (tflocal destroy fails on non-empty versioned buckets)
  echo "[destroy] Emptying S3 buckets..."
  for bucket in $(awslocal s3api list-buckets \
      --query 'Buckets[].Name' --output text 2>/dev/null | tr '\t' '\n' || true); do
    [ -z "$bucket" ] && continue
    # Delete all object versions
    awslocal s3api list-object-versions --bucket "$bucket" \
        --query 'Versions[].[Key,VersionId]' --output text 2>/dev/null \
      | while read -r key vid; do
          [ -z "${key:-}" ] || [ -z "${vid:-}" ] || [ "$key" = "None" ] && continue
          awslocal s3api delete-object --bucket "$bucket" --key "$key" --version-id "$vid" >/dev/null || true
        done
    # Delete all delete markers
    awslocal s3api list-object-versions --bucket "$bucket" \
        --query 'DeleteMarkers[].[Key,VersionId]' --output text 2>/dev/null \
      | while read -r key vid; do
          [ -z "${key:-}" ] || [ -z "${vid:-}" ] || [ "$key" = "None" ] && continue
          awslocal s3api delete-object --bucket "$bucket" --key "$key" --version-id "$vid" >/dev/null || true
        done
    # Delete current objects
    awslocal s3api list-objects-v2 --bucket "$bucket" \
        --query 'Contents[].Key' --output text 2>/dev/null \
      | tr '\t' '\n' \
      | while IFS= read -r key; do
          [ -z "$key" ] || [ "$key" = "None" ] && continue
          awslocal s3api delete-object --bucket "$bucket" --key "$key" >/dev/null || true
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
