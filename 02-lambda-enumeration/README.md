# Lambda Enumeration

**Theme:** FinTrust Serverless Platform · **Services:** Lambda, IAM, SQS, STS
**Type:** Practice arena — enumeration commands, function creation, code editing

---

## Quick Start

```bash
chmod +x start.sh destroy.sh
./start.sh
```

When done:

```bash
./destroy.sh
```

---

## Environment Map

### Lambda Functions

| Function | Runtime | Published Versions | Layer | Function URL | Event Source | Resource Policy |
|----------|---------|-------------------|-------|--------------|-------------|-----------------|
| `payment-processor` | python3.11 | v1, v2 | fintrust-utils | ✓ NONE (public) | — | API Gateway |
| `audit-logger` | python3.11 | — | — | ✓ AWS_IAM | SQS | — |
| `data-transformer` | nodejs18.x | — | fintrust-crypto | — | — | DataPipelineRole |
| `report-generator` | python3.11 | — | — | — | — | — |

### Lambda Layers

| Layer | Version | Runtimes | Policy |
|-------|---------|----------|--------|
| `fintrust-utils` | 1 | python3.11, python3.10 | Public (`principal: *`) — misconfiguration |
| `fintrust-crypto` | 1 | python3.11, python3.10 | Same-account only |

### SQS Queues

| Queue | Purpose |
|-------|---------|
| `fintrust-audit-queue` | Event source for `audit-logger` |
| `fintrust-payment-dlq` | Failure destination for `payment-processor` |

### Aliases (payment-processor)

| Alias | Points to |
|-------|----------|
| `prod` | v1 |
| `staging` | $LATEST |

---

## Part 1: Function Enumeration

### List all functions

```bash
awslocal lambda list-functions

# Just the names
awslocal lambda list-functions --query "Functions[].FunctionName"

# Name, runtime, and role
awslocal lambda list-functions \
  --query "Functions[].{Name:FunctionName,Runtime:Runtime,Role:Role}"
```

### Get a single function

```bash
# By name
awslocal lambda get-function --function-name payment-processor

# By ARN (same result)
awslocal lambda get-function \
  --function-name arn:aws:lambda:us-east-1:000000000000:function:payment-processor

# A specific published version
awslocal lambda get-function --function-name payment-processor:1

# A specific alias
awslocal lambda get-function --function-name payment-processor:prod
```

### List published versions

```bash
# payment-processor has v1 and v2 (seeded)
awslocal lambda list-versions-by-function --function-name payment-processor

# Just version numbers and descriptions
awslocal lambda list-versions-by-function \
  --function-name payment-processor \
  --query "Versions[].{Version:Version,Description:Description}"
```

### Download the function's code

```bash
# Get-function returns a presigned URL under Code.Location
awslocal lambda get-function \
  --function-name payment-processor \
  --query "Code.Location" \
  --output text

# Download and inspect
CODE_URL=$(awslocal lambda get-function \
  --function-name payment-processor \
  --query "Code.Location" --output text)

curl -s -L "$CODE_URL" -o /tmp/payment_processor.zip
unzip -o /tmp/payment_processor.zip -d /tmp/payment_processor_code/
cat /tmp/payment_processor_code/payment_processor.py
```

### Get function configuration

`get-function-configuration` returns the execution config without the code download URL — useful for quickly checking role, runtime, handler, env vars, layers, and timeout.

```bash
awslocal lambda get-function-configuration --function-name payment-processor

# Specific fields
awslocal lambda get-function-configuration \
  --function-name payment-processor \
  --query "{Role:Role,Runtime:Runtime,Handler:Handler,Timeout:Timeout,MemorySize:MemorySize,Layers:Layers}"

# Check environment variables (may contain secrets)
awslocal lambda get-function-configuration \
  --function-name payment-processor \
  --query "Environment.Variables"

# Check a specific alias version config
awslocal lambda get-function-configuration \
  --function-name payment-processor:prod
```

### Get the resource-based policy

Resource-based policies control who can *invoke* the function (not what the function itself can do — that's the execution role).

```bash
# payment-processor allows API Gateway to invoke it
awslocal lambda get-policy --function-name payment-processor

# Parse the JSON string inside the response
awslocal lambda get-policy \
  --function-name payment-processor \
  --query "Policy" --output text | python3 -m json.tool

# data-transformer allows DataPipelineRole to invoke it
awslocal lambda get-policy --function-name data-transformer \
  --query "Policy" --output text | python3 -m json.tool

# audit-logger has no resource policy — this will return an error
awslocal lambda get-policy --function-name audit-logger
```

### List event source mappings

Event source mappings connect Lambda to streaming/queueing services (SQS, DynamoDB Streams, Kinesis).

```bash
# audit-logger has an SQS event source
awslocal lambda list-event-source-mappings --function-name audit-logger

# payment-processor has no event source — returns empty list
awslocal lambda list-event-source-mappings --function-name payment-processor

# List all event source mappings in the account (no --function-name)
awslocal lambda list-event-source-mappings

# Key fields: source ARN, batch size, state, function ARN
awslocal lambda list-event-source-mappings \
  --function-name audit-logger \
  --query "EventSourceMappings[].{Source:EventSourceArn,BatchSize:BatchSize,State:State}"
```

### Get event invoke configuration

This controls retry behaviour and async destinations — useful for knowing whether failed invocations will alert someone.

```bash
# payment-processor: max 2 retries, failures go to DLQ
awslocal lambda get-function-event-invoke-config \
  --function-name payment-processor

# audit-logger: no retries, success and failure destinations configured
awslocal lambda get-function-event-invoke-config \
  --function-name audit-logger

# report-generator has no config — returns ResourceNotFoundException
awslocal lambda get-function-event-invoke-config \
  --function-name report-generator
```

### List and get function URL configs

Function URLs expose Lambda directly over HTTPS. `authorization_type: NONE` means no authentication — anyone can invoke the function.

```bash
# List all URL configs for a function
awslocal lambda list-function-url-configs --function-name payment-processor
awslocal lambda list-function-url-configs --function-name audit-logger

# Get details including the URL and auth method
awslocal lambda get-function-url-config --function-name payment-processor

# Just the URL and auth type
awslocal lambda get-function-url-config \
  --function-name payment-processor \
  --query "{URL:FunctionUrl,AuthType:AuthType}"

# audit-logger uses AWS_IAM — authentication required
awslocal lambda get-function-url-config \
  --function-name audit-logger \
  --query "{URL:FunctionUrl,AuthType:AuthType}"

# Invoke the public URL directly (no credentials needed)
PAYMENT_URL=$(awslocal lambda get-function-url-config \
  --function-name payment-processor \
  --query "FunctionUrl" --output text)

curl -s -X POST "$PAYMENT_URL" \
  -H "Content-Type: application/json" \
  -d '{"transaction_id": "tx-001", "amount": 100}' | python3 -m json.tool
```

### List aliases

```bash
awslocal lambda list-aliases --function-name payment-processor

# Show alias name, version it points to, and description
awslocal lambda list-aliases \
  --function-name payment-processor \
  --query "Aliases[].{Name:Name,Version:FunctionVersion,Description:Description}"
```

---

## Part 2: Layer Enumeration

### List all layers

```bash
awslocal lambda list-layers

# With compatible runtime filter
awslocal lambda list-layers --compatible-runtime python3.11

# Just names and latest version ARNs
awslocal lambda list-layers \
  --query "Layers[].{Name:LayerName,ARN:LatestMatchingVersion.LayerVersionArn}"
```

### Get layer version by ARN

```bash
UTILS_ARN=$(awslocal lambda list-layers \
  --query "Layers[?LayerName=='fintrust-utils'].LatestMatchingVersion.LayerVersionArn" \
  --output text)

awslocal lambda get-layer-version-by-arn --arn "$UTILS_ARN"
```

### Get layer version details

```bash
# Get details including code download link
awslocal lambda get-layer-version \
  --layer-name fintrust-utils \
  --version-number 1

awslocal lambda get-layer-version \
  --layer-name fintrust-crypto \
  --version-number 1

# Download and inspect the layer code
LAYER_URL=$(awslocal lambda get-layer-version \
  --layer-name fintrust-utils \
  --version-number 1 \
  --query "Content.Location" --output text)

curl -s -L "$LAYER_URL" -o /tmp/fintrust_utils_layer.zip
unzip -o /tmp/fintrust_utils_layer.zip -d /tmp/fintrust_utils_layer/
cat /tmp/fintrust_utils_layer/python/fintrust_utils.py
```

### Get layer version policy

Layer policies control who can use (pull) the layer. `principal: *` means any AWS account — a misconfiguration that exposes internal library code.

```bash
# fintrust-utils is publicly accessible — misconfiguration
awslocal lambda get-layer-version-policy \
  --layer-name fintrust-utils \
  --version-number 1

awslocal lambda get-layer-version-policy \
  --layer-name fintrust-utils \
  --version-number 1 \
  --query "Policy" --output text | python3 -m json.tool

# fintrust-crypto is restricted to same account only
awslocal lambda get-layer-version-policy \
  --layer-name fintrust-crypto \
  --version-number 1 \
  --query "Policy" --output text | python3 -m json.tool
```

---

## Part 3: Invoke Functions

```bash
# Invoke payment-processor synchronously
awslocal lambda invoke \
  --function-name payment-processor \
  --payload '{"transaction_id": "tx-001", "amount": 99.99}' \
  /tmp/out.json
cat /tmp/out.json | python3 -m json.tool

# Invoke via alias
awslocal lambda invoke \
  --function-name payment-processor:prod \
  --payload '{"transaction_id": "tx-002"}' \
  /tmp/out_prod.json
cat /tmp/out_prod.json

# Invoke a specific version
awslocal lambda invoke \
  --function-name payment-processor:1 \
  --payload '{}' \
  /tmp/out_v1.json

# Invoke data-transformer (Node.js)
awslocal lambda invoke \
  --function-name data-transformer \
  --payload '{"records": [{"id": 1, "value": "hello"}]}' \
  /tmp/out_transform.json
cat /tmp/out_transform.json | python3 -m json.tool

# Invoke report-generator
awslocal lambda invoke \
  --function-name report-generator \
  --payload '{"user": "alice"}' \
  /tmp/out_report.json
cat /tmp/out_report.json | python3 -m json.tool
```

---

## Part 4: Create Your Own Lambda Function

### Step 1 — Write the handler

```bash
cat > /tmp/hello.py <<'EOF'
import json


def handler(event, context):
    name = event.get("name", "World")
    return {
        "statusCode": 200,
        "body": json.dumps({"message": f"Hello, {name}!"}),
    }
EOF
```

### Step 2 — Package it

```bash
cd /tmp && zip hello.zip hello.py
```

### Step 3 — Get the role ARN to use

```bash
ROLE_ARN=$(awslocal iam get-role \
  --role-name ReportGeneratorRole \
  --query "Role.Arn" --output text)
echo "$ROLE_ARN"
```

### Step 4 — Create the function

```bash
awslocal lambda create-function \
  --function-name my-hello-function \
  --runtime python3.11 \
  --role "$ROLE_ARN" \
  --handler hello.handler \
  --zip-file fileb:///tmp/hello.zip \
  --timeout 10 \
  --memory-size 128 \
  --description "My first Lambda"
```

### Step 5 — Invoke it

```bash
awslocal lambda invoke \
  --function-name my-hello-function \
  --payload '{"name": "FinTrust"}' \
  /tmp/hello_out.json

cat /tmp/hello_out.json
# Expected: {"statusCode": 200, "body": "{\"message\": \"Hello, FinTrust!\"}"}
```

### Step 6 — Verify it's in the list

```bash
awslocal lambda list-functions --query "Functions[?FunctionName=='my-hello-function']"
```

---

## Part 5: Edit an Existing Lambda Function

### Update the function code

```bash
cat > /tmp/hello_v2.py <<'EOF'
import json
import datetime


def handler(event, context):
    name = event.get("name", "World")
    greeting = event.get("greeting", "Hello")
    timestamp = datetime.datetime.utcnow().isoformat()
    return {
        "statusCode": 200,
        "body": json.dumps({
            "message": f"{greeting}, {name}!",
            "timestamp": timestamp,
        }),
    }
EOF

cd /tmp && zip hello_v2.zip hello_v2.py

awslocal lambda update-function-code \
  --function-name my-hello-function \
  --zip-file fileb:///tmp/hello_v2.zip
```

### Update function configuration

```bash
# Change timeout, memory, and add environment variables
awslocal lambda update-function-configuration \
  --function-name my-hello-function \
  --timeout 30 \
  --memory-size 256 \
  --description "v2 - added greeting and timestamp" \
  --environment "Variables={APP_ENV=staging,FEATURE_FLAG=true}"

# Verify the changes
awslocal lambda get-function-configuration \
  --function-name my-hello-function \
  --query "{Timeout:Timeout,MemorySize:MemorySize,Env:Environment.Variables}"
```

### Invoke the updated version

```bash
awslocal lambda invoke \
  --function-name my-hello-function \
  --payload '{"name": "Security", "greeting": "Greetings"}' \
  /tmp/hello_v2_out.json

cat /tmp/hello_v2_out.json
```

### Publish a version

```bash
awslocal lambda publish-version \
  --function-name my-hello-function \
  --description "v2 - greeting and timestamp"

# List versions
awslocal lambda list-versions-by-function --function-name my-hello-function
```

### Create an alias

```bash
# Point 'live' alias to version 1
awslocal lambda create-alias \
  --function-name my-hello-function \
  --name live \
  --function-version 1 \
  --description "Stable release"

# Point 'canary' alias to version 2
awslocal lambda create-alias \
  --function-name my-hello-function \
  --name canary \
  --function-version 2 \
  --description "New version under test"

# Invoke by alias
awslocal lambda invoke \
  --function-name my-hello-function:live \
  --payload '{"name": "alias-test"}' \
  /tmp/alias_out.json

# Update alias to point to new version
awslocal lambda update-alias \
  --function-name my-hello-function \
  --name live \
  --function-version 2
```

---

## Part 6: Update an Existing Lab Function

Edit `report-generator` to add request validation:

```bash
cat > /tmp/report_generator_v2.py <<'EOF'
import json
import os

VALID_FORMATS = ["json", "csv", "pdf"]


def handler(event, context):
    fmt = event.get("format", os.getenv("REPORT_FORMAT", "json"))
    user = event.get("user", "anonymous")

    if fmt not in VALID_FORMATS:
        return {
            "statusCode": 400,
            "body": json.dumps({"error": f"Invalid format: {fmt}. Use one of {VALID_FORMATS}"}),
        }

    return {
        "statusCode": 200,
        "body": json.dumps({
            "report_format": fmt,
            "output_bucket": os.getenv("OUTPUT_BUCKET", "unset"),
            "status": "generated",
            "requested_by": user,
        }),
    }
EOF

cd /tmp && zip report_generator_v2.zip report_generator_v2.py

awslocal lambda update-function-code \
  --function-name report-generator \
  --zip-file fileb:///tmp/report_generator_v2.zip \
  --handler report_generator_v2.handler

# Wait for the update to propagate
awslocal lambda wait function-updated --function-name report-generator

# Test valid format
awslocal lambda invoke \
  --function-name report-generator \
  --payload '{"user": "alice", "format": "csv"}' \
  /tmp/report_v2_out.json && cat /tmp/report_v2_out.json

# Test invalid format
awslocal lambda invoke \
  --function-name report-generator \
  --payload '{"user": "bob", "format": "xml"}' \
  /tmp/report_v2_err.json && cat /tmp/report_v2_err.json
```

---

## Quick Reference

```bash
# ── Enumeration ────────────────────────────────────────────────────────────────
awslocal lambda list-functions
awslocal lambda get-function                    --function-name $fn
awslocal lambda get-function-configuration      --function-name $fn
awslocal lambda list-versions-by-function       --function-name $fn
awslocal lambda list-aliases                    --function-name $fn
awslocal lambda get-policy                      --function-name $fn
awslocal lambda list-event-source-mappings      --function-name $fn
awslocal lambda get-function-event-invoke-config --function-name $fn
awslocal lambda list-function-url-configs       --function-name $fn
awslocal lambda get-function-url-config         --function-name $fn
awslocal lambda list-layers
awslocal lambda get-layer-version-by-arn        --arn $layer_arn
awslocal lambda get-layer-version               --layer-name $name --version-number $v
awslocal lambda get-layer-version-policy        --layer-name $name --version-number $v

# ── Invocation ─────────────────────────────────────────────────────────────────
awslocal lambda invoke --function-name $fn --payload '{}' /tmp/out.json

# ── Create / Edit ──────────────────────────────────────────────────────────────
awslocal lambda create-function     --function-name $fn --runtime python3.11 \
                                    --role $role_arn --handler $handler \
                                    --zip-file fileb://$zip
awslocal lambda update-function-code          --function-name $fn --zip-file fileb://$zip
awslocal lambda update-function-configuration --function-name $fn --timeout 30
awslocal lambda publish-version               --function-name $fn --description "..."
awslocal lambda create-alias  --function-name $fn --name $alias --function-version $v
awslocal lambda update-alias  --function-name $fn --name $alias --function-version $v
```
