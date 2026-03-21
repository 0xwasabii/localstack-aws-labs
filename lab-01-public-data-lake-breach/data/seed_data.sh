#!/usr/bin/env bash
# Lab 01 — additional seed data uploaded directly via awslocal.
# Terraform already seeds core reports. This script adds extra files that make
# the data lake feel like an active, live environment.
set -euo pipefail

BUCKET="reports-data-lake"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "[seed] Uploading additional files to s3://$BUCKET ..."

# ── ops-summary-q1-2025.txt ───────────────────────────────────────────────────
cat > "$TMP/ops-summary.txt" <<'EOF'
NovaCrest Analytics — Operational Summary Q1 2025
==================================================
Region         : US-East
Quarter        : Q1-2025
Revenue        : $3,910,000
Operating Costs: $1,870,000
Net Margin     : 52.2%
Headcount      : 198
Incidents      : 0 P1 / 2 P2
EOF
awslocal s3api put-object \
  --bucket "$BUCKET" \
  --key "reports/ops-summary-q1-2025.txt" \
  --body "$TMP/ops-summary.txt" \
  --content-type "text/plain" >/dev/null

# ── employee-directory-2025.csv ───────────────────────────────────────────────
cat > "$TMP/employees.csv" <<'EOF'
id,name,department,role,email,salary
EMP-001,Sarah Mitchell,Engineering,Staff Engineer,s.mitchell@novacrest.io,148000
EMP-002,James Okafor,Finance,Financial Controller,j.okafor@novacrest.io,132000
EMP-003,Priya Sharma,Analytics,Data Scientist,p.sharma@novacrest.io,124000
EMP-004,Tom Brennan,Operations,DevOps Engineer,t.brennan@novacrest.io,118000
EMP-005,Lisa Chen,Legal,General Counsel,l.chen@novacrest.io,155000
EOF
awslocal s3api put-object \
  --bucket "$BUCKET" \
  --key "reports/employee-directory-2025.csv" \
  --body "$TMP/employees.csv" \
  --content-type "text/csv" >/dev/null

# ── system-audit-march-2025.json ──────────────────────────────────────────────
cat > "$TMP/audit.json" <<'EOF'
{
  "auditDate": "2025-03-14",
  "auditedBy": "internal-security-team",
  "findings": [
    {
      "severity": "HIGH",
      "finding": "S3 bucket public-access-block disabled on reports-data-lake",
      "remediation": "Enable block-public-policy and restrict-public-buckets",
      "status": "OPEN"
    },
    {
      "severity": "HIGH",
      "finding": "Lambda execution role analytics-lambda-role has wildcard Action and Resource",
      "remediation": "Apply least-privilege IAM policy",
      "status": "OPEN"
    },
    {
      "severity": "MEDIUM",
      "finding": "Developer diagnostic endpoint /api/dev/iam-test exposed without authentication",
      "remediation": "Remove endpoint or add IAM authorizer",
      "status": "OPEN"
    }
  ]
}
EOF
awslocal s3api put-object \
  --bucket "$BUCKET" \
  --key "reports/system-audit-march-2025.json" \
  --body "$TMP/audit.json" \
  --content-type "application/json" >/dev/null

# ── processed/metadata.json ───────────────────────────────────────────────────
cat > "$TMP/metadata.json" <<'EOF'
{"status":"active","pipelineVersion":"2.4.1","lastProcessed":"2025-03-14T08:22:11Z","processorFunction":"arn:aws:lambda:us-east-1:000000000000:function:analytics-api","executionRole":"arn:aws:iam::000000000000:role/analytics-lambda-role","source":"terraform-seed"}
EOF
awslocal s3api put-object \
  --bucket "$BUCKET" \
  --key "processed/metadata.json" \
  --body "$TMP/metadata.json" \
  --content-type "application/json" >/dev/null

echo "[seed] Done. Additional files uploaded to $BUCKET."
