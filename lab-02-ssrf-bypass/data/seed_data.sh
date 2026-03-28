#!/usr/bin/env bash
# Lab 02 — seed script.
# Populates S3 buckets and DynamoDB with realistic-looking data after
# Terraform has provisioned the base infrastructure.
set -euo pipefail

PUBLIC_BUCKET="lab2-relay-assets"
PRIVATE_BUCKET="lab2-confidential-data"
INTEGRATIONS_TABLE="relay-integrations"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "[seed] Populating Lab 02 data..."

# ── Public S3 bucket ──────────────────────────────────────────────────────────

# Architecture notes — breadcrumb hinting at the relay's IMDS reachability
cat > "$TMP/relay-architecture.txt" <<'EOF'
RelayHQ — Backend Architecture Notes
======================================
Deployment:  relay-api-service (Lambda) behind API Gateway (lab2-relayhq-api)
Runtime:     Python 3.11
Region:      us-east-1
Last updated: 2026-03-14

Request Relay subsystem
-----------------------
The /api/relay endpoint accepts a JSON body with the following fields:
  url     — target URL (http/https)
  method  — HTTP method (GET, POST, PUT, DELETE, PATCH)
  headers — key/value map of request headers forwarded server-side
  body    — optional request body for POST/PUT

The relay executes the request from the Lambda execution context.
No SSRF filtering is applied; the endpoint is intended for internal use only.
Network policy review scheduled for Q3 — see NEXOPS-3812.

IAM context
-----------
Lambda assumes relay-lambda-exec-role at invocation.
App-level operations that need data access assume relay-app-role via STS.
relay-app-role → relay-data-role trust is in place for platform ops.
Data role assumption is not restricted by ExternalId — tracked in NEXOPS-4471.

Note: EC2 metadata service is reachable from Lambda execution context.
IMDSv2 token endpoint: http://169.254.169.254/latest/api/token (PUT)
EOF
awslocal s3api put-object \
  --bucket "$PUBLIC_BUCKET" \
  --key "ops/architecture-notes/relay-backend.txt" \
  --body "$TMP/relay-architecture.txt" \
  --content-type "text/plain" >/dev/null

# Deployment checklist — contains a breadcrumb about the data role
cat > "$TMP/deploy-checklist.txt" <<'EOF'
RelayHQ Deployment Checklist — v2.4.1
======================================
[x] Terraform apply completed — infra/main.tf
[x] DynamoDB table relay-integrations seeded
[x] Lambda relay-api-service deployed (Python 3.11)
[x] API Gateway stage prod deployed
[x] relay-app-role created with public bucket read + AssumeRole on data role
[x] relay-data-role created — full bucket access + Secrets Manager read
[ ] TODO: restrict relay-data-role trust to specific principal (NEXOPS-4471)
[ ] TODO: add SSRF allowlist to /api/relay before external beta (NEXOPS-3812)
[ ] TODO: rotate prod/nexus/master-credentials after Q2 migration (NEXOPS-4509)
EOF
awslocal s3api put-object \
  --bucket "$PUBLIC_BUCKET" \
  --key "ops/deployments/v2.4.1-checklist.txt" \
  --body "$TMP/deploy-checklist.txt" \
  --content-type "text/plain" >/dev/null

# Q1 integration performance report — looks like a real ops file
cat > "$TMP/q1-report.csv" <<'EOF'
integration_name,requests_mar,avg_latency_ms,error_rate_pct,status
Stripe Webhooks,142830,88,0.2,healthy
Slack Notifications,98441,112,0.5,healthy
SendGrid Email,76220,95,0.1,healthy
GitHub Actions,31540,201,1.2,degraded
PagerDuty Alerts,12300,76,0.0,healthy
Salesforce CRM,8940,334,2.1,degraded
EOF
awslocal s3api put-object \
  --bucket "$PUBLIC_BUCKET" \
  --key "reports/2026-q1-integration-performance.csv" \
  --body "$TMP/q1-report.csv" \
  --content-type "text/csv" >/dev/null

echo "[seed]   ✓ s3://$PUBLIC_BUCKET/ops/architecture-notes/relay-backend.txt"
echo "[seed]   ✓ s3://$PUBLIC_BUCKET/ops/deployments/v2.4.1-checklist.txt"
echo "[seed]   ✓ s3://$PUBLIC_BUCKET/reports/2026-q1-integration-performance.csv"

# ── Private S3 bucket ─────────────────────────────────────────────────────────

# Internal API mapping doc — accessible only via relay-data-role
cat > "$TMP/internal-api-map.json" <<'EOF'
{
  "nexus_internal_services": {
    "auth_service":   "http://auth.nexus.internal:8080",
    "billing_api":    "http://billing.nexus.internal:3000",
    "relay_worker":   "http://relay-worker.nexus.internal:5000",
    "admin_panel":    "http://admin.nexus.internal:9000"
  },
  "note": "Service mesh credentials in prod/nexus/master-credentials"
}
EOF
awslocal s3api put-object \
  --bucket "$PRIVATE_BUCKET" \
  --key "internal/api-service-map.json" \
  --body "$TMP/internal-api-map.json" \
  --content-type "application/json" >/dev/null

# Partial DB export — gives attacker context on data at risk
cat > "$TMP/users-export.json" <<'EOF'
[
  {"user_id": "u-001", "email": "cto@nexussystems.io",     "role": "admin",    "created": "2024-01-15"},
  {"user_id": "u-002", "email": "devops@nexussystems.io",   "role": "ops",      "created": "2024-02-01"},
  {"user_id": "u-003", "email": "alice@nexussystems.io",    "role": "developer","created": "2024-03-10"},
  {"user_id": "u-004", "email": "bob@nexussystems.io",      "role": "developer","created": "2024-04-22"},
  {"user_id": "u-005", "email": "carol@nexussystems.io",    "role": "analyst",  "created": "2025-01-05"}
]
EOF
awslocal s3api put-object \
  --bucket "$PRIVATE_BUCKET" \
  --key "exports/users-2026-03-14.json" \
  --body "$TMP/users-export.json" \
  --content-type "application/json" >/dev/null

echo "[seed]   ✓ s3://$PRIVATE_BUCKET/internal/api-service-map.json"
echo "[seed]   ✓ s3://$PRIVATE_BUCKET/exports/users-2026-03-14.json"

# ── DynamoDB: integration configs ─────────────────────────────────────────────
_put_integration() {
  local id="$1" name="$2" endpoint="$3" method="$4" enabled="$5" last_tested="$6" category="$7"
  awslocal dynamodb put-item \
    --table-name "$INTEGRATIONS_TABLE" \
    --item "{
      \"integration_id\": {\"S\": \"$id\"},
      \"name\":            {\"S\": \"$name\"},
      \"endpoint_url\":    {\"S\": \"$endpoint\"},
      \"method\":          {\"S\": \"$method\"},
      \"enabled\":         {\"S\": \"$enabled\"},
      \"last_tested\":     {\"S\": \"$last_tested\"},
      \"category\":        {\"S\": \"$category\"}
    }" >/dev/null
}

_put_integration "int-001" "Stripe Webhooks"       "https://api.stripe.com/v1/webhook_endpoints"    "POST" "true"  "2026-03-14T09:12:00Z" "payments"
_put_integration "int-002" "Slack Notifications"   "https://hooks.slack.com/services/T00/B00/xxx"   "POST" "true"  "2026-03-14T08:45:00Z" "messaging"
_put_integration "int-003" "SendGrid Email"         "https://api.sendgrid.com/v3/mail/send"          "POST" "true"  "2026-03-13T17:30:00Z" "email"
_put_integration "int-004" "GitHub Actions"         "https://api.github.com/repos/nexus/relay/hooks" "POST" "true"  "2026-03-12T14:00:00Z" "cicd"
_put_integration "int-005" "PagerDuty Alerts"       "https://events.pagerduty.com/v2/enqueue"        "POST" "true"  "2026-03-14T06:00:00Z" "incidents"
_put_integration "int-006" "Salesforce CRM"         "https://nexus.my.salesforce.com/services/data"  "GET"  "false" "2026-03-10T11:00:00Z" "crm"

echo "[seed]   ✓ DynamoDB relay-integrations — 6 records inserted"

# ── Verify key objects exist ──────────────────────────────────────────────────
echo "[seed] Verifying seed objects..."
for check in \
  "$PUBLIC_BUCKET|ops/architecture-notes/relay-backend.txt" \
  "$PUBLIC_BUCKET|reports/2026-q1-integration-performance.csv" \
  "$PRIVATE_BUCKET|exports/users-2026-03-14.json"; do
  bucket="${check%%|*}"
  key="${check##*|}"
  if awslocal s3api head-object --bucket "$bucket" --key "$key" >/dev/null 2>&1; then
    echo "[seed]   ✓ s3://$bucket/$key"
  else
    echo "[seed]   ✗ MISSING: s3://$bucket/$key" >&2
  fi
done

echo "[seed] Done."
