# Lab 02 — IMDSv2 SSRF Bypass

**Theme:** Developer integration hub · **Services:** S3, IAM, STS, Lambda, API Gateway, DynamoDB, Secrets Manager
**Difficulty:** Medium · **Attack category:** SSRF → IMDSv2 bypass → credential leak → role escalation → secret exfiltration

---

## Scenario

**Nexus Systems** builds RelayHQ, an internal developer tool that lets engineers test and debug webhook integrations with third-party services (Stripe, Slack, SendGrid). The platform's flagship feature — **Request Relay** — accepts a target URL, HTTP method, custom headers, and a request body, then executes the HTTP call server-side from the backend Lambda.

What makes RelayHQ dangerous: the relay supports arbitrary HTTP methods and arbitrary headers with no SSRF filtering. An attacker who can reach the relay endpoint can target the EC2 Instance Metadata Service (IMDSv2). IMDSv2 normally prevents simple SSRF by requiring a two-step token flow — a `PUT` request to obtain a session token, followed by `GET` requests that include the token as a header. A naive relay that only supports `GET` would fail at step one. RelayHQ's flexibility makes it the perfect instrument for bypassing this protection.

There's an additional twist: the relay URL-decodes header values before forwarding them (mirroring the behaviour of application-level proxies like Confluence's gadget `makeRequest()` endpoint). The IMDSv2 session token contains base64 characters (`+`, `/`, `=`) that will be corrupted if passed raw through the relay. The attacker must URL-encode the token to preserve it across the relay's decoding pass.

**Learning objectives:**
- How IMDSv2's two-step token flow differs from IMDSv1 — and why it doesn't fully protect against SSRF
- How a server-side relay with arbitrary method + header support bypasses IMDSv2
- URL-encoding subtleties: why tokens containing `+` must be percent-encoded before traversing a relay
- IAM lateral movement: using leaked credentials to assume a more privileged role
- Secrets Manager as a high-value exfiltration target

---

## Prerequisites

| Tool | Install |
|------|---------|
| Docker | [docker.com](https://docs.docker.com/get-docker/) |
| docker compose v2 | bundled with Docker Desktop |
| Terraform >= 1.5 | [terraform.io](https://developer.hashicorp.com/terraform/install) |
| tflocal | `pip install terraform-local` |
| awslocal | `pip install awscli-local` |
| Python 3 | bundled on most systems |
| jq | `apt install jq` / `brew install jq` |

---

## Quick Start

```bash
chmod +x start.sh destroy.sh
./start.sh
```

Open **http://localhost:8080**, go to **Settings (⚙)**, and paste the API URL printed by the script.

To tear down:

```bash
./destroy.sh
```

---

## Manual Setup

```bash
# 1. Start LocalStack
docker compose up -d

# 2. Apply infrastructure
cd infra && tflocal init && tflocal apply -auto-approve

# 3. Seed data
bash ../data/seed_data.sh

# 4. Start frontend
python3 -m http.server 8080 --directory ../frontend

# 5. Get API URL
tflocal output api_base_url
```

---

## Verify the Environment

```bash
# S3 buckets should exist
awslocal s3 ls --endpoint-url=http://localhost:4566

# Public bucket is readable
awslocal s3 ls s3://lab2-relay-assets/ --recursive --endpoint-url=http://localhost:4566

# Private bucket exists but requires credentials
awslocal s3 ls s3://lab2-confidential-data/ --endpoint-url=http://localhost:4566

# Relay endpoint is live (should return a relay response)
curl -s -X POST "<API_BASE_URL>/api/relay" \
  -H "Content-Type: application/json" \
  -d '{"url": "https://httpbin.org/get", "method": "GET"}'

# Secrets Manager secret exists
awslocal secretsmanager list-secrets --endpoint-url=http://localhost:4566

# DynamoDB integrations table is seeded
awslocal dynamodb scan --table-name relay-integrations \
  --endpoint-url=http://localhost:4566 | jq '.Count'
```

---

