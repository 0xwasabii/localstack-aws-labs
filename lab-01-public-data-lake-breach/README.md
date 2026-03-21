# Lab 01 — Public Data Lake Breach

**Theme:** Analytics SaaS · **Services:** S3, IAM, Lambda, API Gateway, STS
**Difficulty:** Easy · **Attack category:** Public S3 + Wildcard IAM + Hidden endpoint → Privilege Escalation

---

## Scenario

NovaCrest Analytics runs an internal data lake portal where business analysts upload quarterly reports and operational summaries. The engineering team built a backend Lambda with a wildcard IAM policy ("to keep things simple during the prototype phase"), left a developer diagnostic endpoint in production, and published the S3 bucket with public-read-write access so the "reporting pipeline stays flexible."

An attacker who discovers this app can read every file in the lake, upload arbitrary objects, and ultimately escalate to full AWS administrator access — all through a single unauthenticated API.

**Learning objectives:**
- Public S3 bucket exposure and what attackers can do with it
- Wildcard IAM policies (`Action: "*", Resource: "*"`) and why they are catastrophic
- Hidden developer endpoints as a foothold for lateral movement
- IAM enumeration via an over-permissive execution context
- Creating persistent backdoor access using discovered credentials

---

## Prerequisites

| Tool | Install |
|------|---------|
| Docker | [docker.com](https://docs.docker.com/get-docker/) |
| docker compose v2 | bundled with Docker Desktop |
| Terraform ≥ 1.5 | [terraform.io](https://developer.hashicorp.com/terraform/install) |
| tflocal | `pip install terraform-local` |
| awslocal | `pip install awscli-local` |
| Python 3 | bundled on most systems |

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
# Wait for: curl http://localhost:4566/_localstack/health

# 2. Apply infrastructure
cd infra
tflocal init
tflocal apply -auto-approve

# 3. Seed data
bash ../data/seed_data.sh

# 4. Start frontend
cd ../frontend
python3 -m http.server 8080

# 5. Get API URL
cd ../infra && tflocal output api_invoke_url
```

---

## Verify the Environment

```bash
# Confirm S3 bucket exists and is public
awslocal s3 ls s3://reports-data-lake/

# Confirm Lambda is deployed
awslocal lambda get-function --function-name analytics-api

# Confirm IAM roles
awslocal iam list-roles --query 'Roles[].RoleName'

# Test the API directly
curl -s "http://localhost:4566/restapis/<API_ID>/prod/_user_request_/api/files"
```

---

