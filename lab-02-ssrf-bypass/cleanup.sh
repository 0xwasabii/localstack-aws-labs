#!/usr/bin/env bash
set -euo pipefail

echo "[cleanup] starting cleanup"

list_buckets() {
  awslocal s3api list-buckets --query 'Buckets[].Name' --output text 2>/dev/null || true
}

delete_bucket_content() {
  local bucket="$1"
  echo "[cleanup] processing bucket: ${bucket}"

  awslocal s3api list-objects-v2 --bucket "$bucket" --query 'Contents[].Key' --output text 2>/dev/null \
    | tr '\t' '\n' \
    | while IFS= read -r key; do
        if [[ -n "${key}" && "${key}" != "None" ]]; then
          awslocal s3api delete-object --bucket "$bucket" --key "$key" >/dev/null || true
        fi
      done

  awslocal s3api list-object-versions --bucket "$bucket" --query 'Versions[].{Key:Key,VersionId:VersionId}' --output text 2>/dev/null \
    | while read -r key version_id; do
        if [[ -n "${key:-}" && -n "${version_id:-}" && "${key}" != "None" && "${version_id}" != "None" ]]; then
          awslocal s3api delete-object --bucket "$bucket" --key "$key" --version-id "$version_id" >/dev/null || true
        fi
      done

  awslocal s3api list-object-versions --bucket "$bucket" --query 'DeleteMarkers[].{Key:Key,VersionId:VersionId}' --output text 2>/dev/null \
    | while read -r key version_id; do
        if [[ -n "${key:-}" && -n "${version_id:-}" && "${key}" != "None" && "${version_id}" != "None" ]]; then
          awslocal s3api delete-object --bucket "$bucket" --key "$key" --version-id "$version_id" >/dev/null || true
        fi
      done

  awslocal s3api list-multipart-uploads --bucket "$bucket" --query 'Uploads[].{Key:Key,UploadId:UploadId}' --output text 2>/dev/null \
    | while read -r key upload_id; do
        if [[ -n "${key:-}" && -n "${upload_id:-}" && "${key}" != "None" && "${upload_id}" != "None" ]]; then
          awslocal s3api abort-multipart-upload --bucket "$bucket" --key "$key" --upload-id "$upload_id" >/dev/null || true
        fi
      done
}

for bucket in $(list_buckets); do
  delete_bucket_content "$bucket"
done

echo "[cleanup] deleting attack-created lambda (if present)"
awslocal lambda delete-function --function-name admin-shell >/dev/null 2>&1 || true

echo "[cleanup] deleting attack-created iam user backup-admin (if present)"
for key_id in $(awslocal iam list-access-keys --user-name backup-admin --query 'AccessKeyMetadata[].AccessKeyId' --output text 2>/dev/null || true); do
  awslocal iam delete-access-key --user-name backup-admin --access-key-id "$key_id" >/dev/null 2>&1 || true
done

for policy_arn in $(awslocal iam list-attached-user-policies --user-name backup-admin --query 'AttachedPolicies[].PolicyArn' --output text 2>/dev/null || true); do
  awslocal iam detach-user-policy --user-name backup-admin --policy-arn "$policy_arn" >/dev/null 2>&1 || true
done

for policy_name in $(awslocal iam list-user-policies --user-name backup-admin --query 'PolicyNames[]' --output text 2>/dev/null || true); do
  awslocal iam delete-user-policy --user-name backup-admin --policy-name "$policy_name" >/dev/null 2>&1 || true
done

awslocal iam delete-user --user-name backup-admin >/dev/null 2>&1 || true

echo "[cleanup] running terraform destroy"
(
  cd infra
  tflocal destroy -auto-approve || true
)

echo "[cleanup] done"
