#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA_DIR="$ROOT_DIR/infra"

if ! command -v awslocal >/dev/null 2>&1; then
  echo "awslocal is required but not found in PATH."
  exit 1
fi

if ! command -v tflocal >/dev/null 2>&1; then
  echo "tflocal is required but not found in PATH."
  exit 1
fi

if ! command -v jq >/dev/null 2>&1; then
  echo "jq is required but not found in PATH."
  exit 1
fi

if [ ! -d "$INFRA_DIR" ]; then
  echo "infra directory not found at: $INFRA_DIR"
  exit 1
fi

cleanup_bucket_once() {
  local bucket="$1"

  echo "[cleanup] Processing bucket: $bucket"

  if ! awslocal s3api head-bucket --bucket "$bucket" >/dev/null 2>&1; then
    echo "  bucket not accessible, skipping"
    return 0
  fi

  local objects_json versions_json uploads_json

  objects_json="$(awslocal s3api list-objects-v2 --bucket "$bucket" 2>/dev/null || echo '{}')"
  echo "$objects_json" | jq -r '.Contents[]?.Key' | while IFS= read -r key; do
    [ -z "$key" ] && continue
    awslocal s3api delete-object --bucket "$bucket" --key "$key" >/dev/null || true
    echo "  deleted object: $key"
  done

  versions_json="$(awslocal s3api list-object-versions --bucket "$bucket" 2>/dev/null || echo '{}')"

  echo "$versions_json" | jq -r '.Versions[]? | @base64' | while IFS= read -r row; do
    [ -z "$row" ] && continue
    local obj key version_id
    obj="$(echo "$row" | base64 -d)"
    key="$(echo "$obj" | jq -r '.Key')"
    version_id="$(echo "$obj" | jq -r '.VersionId')"
    [ -z "$key" ] && continue
    [ -z "$version_id" ] && continue
    awslocal s3api delete-object --bucket "$bucket" --key "$key" --version-id "$version_id" >/dev/null || true
    echo "  deleted version: $key ($version_id)"
  done

  echo "$versions_json" | jq -r '.DeleteMarkers[]? | @base64' | while IFS= read -r row; do
    [ -z "$row" ] && continue
    local obj key version_id
    obj="$(echo "$row" | base64 -d)"
    key="$(echo "$obj" | jq -r '.Key')"
    version_id="$(echo "$obj" | jq -r '.VersionId')"
    [ -z "$key" ] && continue
    [ -z "$version_id" ] && continue
    awslocal s3api delete-object --bucket "$bucket" --key "$key" --version-id "$version_id" >/dev/null || true
    echo "  deleted delete-marker: $key ($version_id)"
  done

  uploads_json="$(awslocal s3api list-multipart-uploads --bucket "$bucket" 2>/dev/null || echo '{}')"
  echo "$uploads_json" | jq -r '.Uploads[]? | @base64' | while IFS= read -r row; do
    [ -z "$row" ] && continue
    local obj key upload_id
    obj="$(echo "$row" | base64 -d)"
    key="$(echo "$obj" | jq -r '.Key')"
    upload_id="$(echo "$obj" | jq -r '.UploadId')"
    [ -z "$key" ] && continue
    [ -z "$upload_id" ] && continue
    awslocal s3api abort-multipart-upload --bucket "$bucket" --key "$key" --upload-id "$upload_id" >/dev/null || true
    echo "  aborted multipart upload: $key ($upload_id)"
  done
}

bucket_has_content() {
  local bucket="$1"
  local objects_json versions_json uploads_json

  objects_json="$(awslocal s3api list-objects-v2 --bucket "$bucket" 2>/dev/null || echo '{}')"
  versions_json="$(awslocal s3api list-object-versions --bucket "$bucket" 2>/dev/null || echo '{}')"
  uploads_json="$(awslocal s3api list-multipart-uploads --bucket "$bucket" 2>/dev/null || echo '{}')"

  local key_count version_count marker_count upload_count
  key_count="$(echo "$objects_json" | jq -r '.KeyCount // 0')"
  version_count="$(echo "$versions_json" | jq -r '(.Versions // []) | length')"
  marker_count="$(echo "$versions_json" | jq -r '(.DeleteMarkers // []) | length')"
  upload_count="$(echo "$uploads_json" | jq -r '(.Uploads // []) | length')"

  if [ "$key_count" -gt 0 ] || [ "$version_count" -gt 0 ] || [ "$marker_count" -gt 0 ] || [ "$upload_count" -gt 0 ]; then
    return 0
  fi

  return 1
}

cleanup_all_buckets() {
  local buckets_json
  buckets_json="$(awslocal s3api list-buckets 2>/dev/null || echo '{}')"

  local bucket_count
  bucket_count="$(echo "$buckets_json" | jq -r '(.Buckets // []) | length')"

  if [ "$bucket_count" -eq 0 ]; then
    echo "[cleanup] No buckets found"
    return 0
  fi

  echo "[cleanup] Found $bucket_count bucket(s)"

  echo "$buckets_json" | jq -r '.Buckets[]?.Name' | while IFS= read -r bucket; do
    [ -z "$bucket" ] && continue

    local pass=1
    while [ "$pass" -le 5 ]; do
      cleanup_bucket_once "$bucket"
      if bucket_has_content "$bucket"; then
        echo "  bucket still has content, repeating pass $((pass + 1))"
      else
        echo "  bucket content fully removed"
        break
      fi
      pass=$((pass + 1))
    done
  done
}

cleanup_all_buckets

echo "[cleanup] Removing attack-created Lambda function if present"
awslocal lambda delete-function --function-name admin-shell >/dev/null 2>&1 || true

echo "[cleanup] Removing attack-created IAM user if present"
if awslocal iam get-user --user-name backup-admin >/dev/null 2>&1; then
  key_ids=$(awslocal iam list-access-keys --user-name backup-admin --query 'AccessKeyMetadata[].AccessKeyId' --output text 2>/dev/null || true)
  if [ -n "${key_ids//[[:space:]]/}" ]; then
    while IFS= read -r key_id; do
      [ -z "$key_id" ] && continue
      awslocal iam delete-access-key --user-name backup-admin --access-key-id "$key_id" >/dev/null || true
      echo "  deleted access key: $key_id"
    done <<< "$(printf '%s\n' $key_ids)"
  fi

  awslocal iam detach-user-policy \
    --user-name backup-admin \
    --policy-arn arn:aws:iam::aws:policy/AdministratorAccess >/dev/null 2>&1 || true

  awslocal iam delete-user --user-name backup-admin >/dev/null 2>&1 || true
  echo "  deleted user: backup-admin"
fi

echo "[cleanup] Running tflocal destroy"
cd "$INFRA_DIR"
tflocal destroy -auto-approve

echo "[cleanup] Completed"
