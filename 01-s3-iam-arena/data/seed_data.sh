#!/usr/bin/env bash
set -euo pipefail

echo "[seed] Uploading SSH public keys for alice and bob..."

for user in alice bob; do
  ssh-keygen -t rsa -b 2048 -f "/tmp/${user}_arena_key" -N "" -C "${user}@fintrust.lab" -q 2>/dev/null || true
  awslocal iam upload-ssh-public-key \
    --user-name "$user" \
    --ssh-public-key-body "$(cat /tmp/${user}_arena_key.pub)" >/dev/null
  echo "[seed]   ✓ SSH key uploaded for $user"
done

echo "[seed] Creating login profiles (console access) for alice and dave..."

for user in alice dave; do
  awslocal iam create-login-profile \
    --user-name "$user" \
    --password "FinTrust@2026!" \
    --no-password-reset-required >/dev/null 2>&1 || true
  echo "[seed]   ✓ Login profile created for $user"
done

echo "[seed] Creating versioned objects in arena-public-docs..."

BUCKET="arena-public-docs"

printf "Annual Report 2026 — DRAFT (v1)\nStatus: In review\nPrepared by: finance@fintrust.io\n" \
  | awslocal s3 cp - "s3://$BUCKET/reports/annual-report.txt" --content-type text/plain >/dev/null

printf "Annual Report 2026 — FINAL (v2)\nStatus: Approved\nSigned off by: CFO\n" \
  | awslocal s3 cp - "s3://$BUCKET/reports/annual-report.txt" --content-type text/plain >/dev/null

echo "[seed]   ✓ Two versions of reports/annual-report.txt created"

echo "[seed] Done. Lab 04 environment ready."
