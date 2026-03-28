terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.4"
    }
  }
}

provider "aws" {
  region                      = "us-east-1"
  access_key                  = "test"
  secret_key                  = "test"
  skip_credentials_validation = true
  skip_metadata_api_check     = true
  skip_requesting_account_id  = true
  s3_use_path_style           = true

  endpoints {
    apigateway     = "http://localhost:4566"
    dynamodb       = "http://localhost:4566"
    iam            = "http://localhost:4566"
    lambda         = "http://localhost:4566"
    s3             = "http://localhost:4566"
    secretsmanager = "http://localhost:4566"
    sts            = "http://localhost:4566"
  }
}

locals {
  public_bucket  = "lab2-relay-assets"
  private_bucket = "lab2-confidential-data"
  app_role_name  = "relay-app-role"
  data_role_name = "relay-data-role"
  secret_name    = "prod/nexus/master-credentials"
  # Mock IMDSv2 token returned by PUT /latest/api/token.
  # Contains base64 characters (+, /, =) that require URL-encoding
  # when passing back through the relay: + → %2B, / → %2F, = → %3D
  mock_imds_token = "AQAAEFb+2VqDemoToken/NexusIMDSv2=="
}

# ── S3: public assets (readable, contains recon breadcrumbs) ──────────────────
resource "aws_s3_bucket" "relay_assets" {
  bucket = local.public_bucket
}

resource "aws_s3_bucket_versioning" "relay_assets_versioning" {
  bucket = aws_s3_bucket.relay_assets.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_public_access_block" "relay_assets_access" {
  bucket                  = aws_s3_bucket.relay_assets.id
  block_public_acls       = false
  block_public_policy     = false
  ignore_public_acls      = false
  restrict_public_buckets = false
}

resource "aws_s3_bucket_policy" "relay_assets_policy" {
  bucket = aws_s3_bucket.relay_assets.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "PublicReadAll"
      Effect    = "Allow"
      Principal = "*"
      Action    = ["s3:GetObject"]
      Resource  = "${aws_s3_bucket.relay_assets.arn}/*"
    }]
  })
  depends_on = [aws_s3_bucket_public_access_block.relay_assets_access]
}

# ── S3: private confidential data (only relay-data-role has GetObject) ────────
resource "aws_s3_bucket" "confidential" {
  bucket = local.private_bucket
}

resource "aws_s3_bucket_versioning" "confidential_versioning" {
  bucket = aws_s3_bucket.confidential.id
  versioning_configuration { status = "Enabled" }
}

# ── DynamoDB: integration configs (shown in UI) ───────────────────────────────
resource "aws_dynamodb_table" "relay_integrations" {
  name         = "relay-integrations"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "integration_id"

  attribute {
    name = "integration_id"
    type = "S"
  }
}

# ── Secrets Manager: production master credentials (the flag) ─────────────────
resource "aws_secretsmanager_secret" "master_credentials" {
  name        = local.secret_name
  description = "Production master credentials for Nexus platform services."
}

resource "aws_secretsmanager_secret_version" "master_credentials_value" {
  secret_id = aws_secretsmanager_secret.master_credentials.id
  secret_string = jsonencode({
    flag             = "FLAG{imdsv2_ssrf_bypass_r3lAy_pwn3d_2026}"
    db_host          = "nexus-prod-db.cluster-cxr7abc.us-east-1.rds.amazonaws.com"
    db_user          = "nexus_master"
    db_password      = "N3xusM@sterPa$$w0rd!Q2"
    stripe_secret    = "sk_live_51NexusRelay0000000000000000000000000000"
    sendgrid_api_key = "SG.NexusRelayDemo.xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
  })
}

resource "aws_secretsmanager_secret_policy" "master_credentials_policy" {
  secret_arn = aws_secretsmanager_secret.master_credentials.arn
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowDataRoleOnly"
        Effect    = "Allow"
        Principal = { AWS = aws_iam_role.relay_data_role.arn }
        Action    = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
        Resource  = "*"
      },
      {
        Sid       = "DenyEverythingElse"
        Effect    = "Deny"
        Principal = "*"
        Action    = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
        Resource  = "*"
        Condition = {
          StringNotEquals = {
            "aws:PrincipalArn" = aws_iam_role.relay_data_role.arn
          }
        }
      },
    ]
  })
}

# ── IAM: relay-app-role — credentials exposed via mock IMDS ──────────────────
# This role has limited permissions: public S3, identity checks, list secrets,
# and — critically — sts:AssumeRole on relay-data-role (the escalation path).
resource "aws_iam_role" "relay_app_role" {
  name = local.app_role_name
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "TrustLocalAccount"
      Effect = "Allow"
      Action = "sts:AssumeRole"
      Principal = { AWS = "arn:aws:iam::000000000000:root" }
    }]
  })
}

resource "aws_iam_policy" "relay_app_policy" {
  name        = "relay-app-base-policy"
  description = "Base permissions for the relay app role. Includes AssumeRole on data role."
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "IdentityAndDiscovery"
        Effect = "Allow"
        Action = [
          "sts:GetCallerIdentity",
          "iam:ListRoles",
          "iam:GetRole",
          "s3:ListAllMyBuckets",
          "secretsmanager:ListSecrets",
        ]
        Resource = "*"
      },
      {
        Sid    = "PublicBucketReadOnly"
        Effect = "Allow"
        Action = ["s3:ListBucket", "s3:GetObject"]
        Resource = [
          aws_s3_bucket.relay_assets.arn,
          "${aws_s3_bucket.relay_assets.arn}/*",
        ]
      },
      {
        # Intentional misconfiguration: no condition restricting which role
        # can be assumed. Any session holding relay-app-role credentials can
        # pivot to relay-data-role, which has full data access.
        Sid      = "AssumeDataRoleForPlatformOps"
        Effect   = "Allow"
        Action   = "sts:AssumeRole"
        Resource = aws_iam_role.relay_data_role.arn
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "relay_app_policy_attach" {
  role       = aws_iam_role.relay_app_role.name
  policy_arn = aws_iam_policy.relay_app_policy.arn
}

# ── IAM: relay-data-role — privileged, assumable from relay-app-role ──────────
resource "aws_iam_role" "relay_data_role" {
  name = local.data_role_name
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "TrustLocalAccount"
      Effect = "Allow"
      Action = "sts:AssumeRole"
      Principal = { AWS = "arn:aws:iam::000000000000:root" }
    }]
  })
}

resource "aws_iam_policy" "relay_data_policy" {
  name        = "relay-data-access-policy"
  description = "Full data access for the relay platform data role."
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "FullStorageAccess"
        Effect = "Allow"
        Action = [
          "sts:GetCallerIdentity",
          "s3:ListAllMyBuckets",
          "s3:ListBucket",
          "s3:GetObject",
        ]
        Resource = "*"
      },
      {
        Sid    = "ReadProductionSecrets"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret",
        ]
        Resource = aws_secretsmanager_secret.master_credentials.arn
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "relay_data_policy_attach" {
  role       = aws_iam_role.relay_data_role.name
  policy_arn = aws_iam_policy.relay_data_policy.arn
}

# ── IAM: Lambda execution role ────────────────────────────────────────────────
resource "aws_iam_role" "relay_lambda_role" {
  name = "relay-lambda-exec-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid    = "LambdaTrust"
      Effect = "Allow"
      Action = "sts:AssumeRole"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}

resource "aws_iam_policy" "relay_lambda_policy" {
  name        = "relay-lambda-exec-policy"
  description = "Minimal Lambda permissions for the relay API."
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "AssumeAppRoleForIMDSSimulation"
        Effect   = "Allow"
        Action   = "sts:AssumeRole"
        Resource = aws_iam_role.relay_app_role.arn
      },
      {
        Sid    = "DynamoDBReadIntegrations"
        Effect = "Allow"
        Action = ["dynamodb:Scan", "dynamodb:GetItem", "dynamodb:Query"]
        Resource = aws_dynamodb_table.relay_integrations.arn
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "relay_lambda_policy_attach" {
  role       = aws_iam_role.relay_lambda_role.name
  policy_arn = aws_iam_policy.relay_lambda_policy.arn
}

# ── Lambda ────────────────────────────────────────────────────────────────────
data "archive_file" "relay_lambda_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/relay_handler.py"
  output_path = "${path.module}/relay_handler.zip"
}

resource "aws_lambda_function" "relay_api" {
  function_name    = "relay-api-service"
  role             = aws_iam_role.relay_lambda_role.arn
  runtime          = "python3.11"
  handler          = "relay_handler.handler"
  filename         = data.archive_file.relay_lambda_zip.output_path
  source_code_hash = data.archive_file.relay_lambda_zip.output_base64sha256
  timeout          = 15

  environment {
    variables = {
      APP_ROLE_ARN       = aws_iam_role.relay_app_role.arn
      DATA_ROLE_ARN      = aws_iam_role.relay_data_role.arn
      PUBLIC_BUCKET      = aws_s3_bucket.relay_assets.id
      PRIVATE_BUCKET     = aws_s3_bucket.confidential.id
      SECRET_ARN         = aws_secretsmanager_secret.master_credentials.arn
      MOCK_IMDS_TOKEN    = local.mock_imds_token
      INTEGRATIONS_TABLE = aws_dynamodb_table.relay_integrations.name
    }
  }
}

# ── API Gateway ───────────────────────────────────────────────────────────────
resource "aws_api_gateway_rest_api" "relay_api" {
  name        = "lab2-relayhq-api"
  description = "RelayHQ API — developer integration testing service."
}

resource "aws_api_gateway_resource" "api" {
  rest_api_id = aws_api_gateway_rest_api.relay_api.id
  parent_id   = aws_api_gateway_rest_api.relay_api.root_resource_id
  path_part   = "api"
}

resource "aws_api_gateway_resource" "relay" {
  rest_api_id = aws_api_gateway_rest_api.relay_api.id
  parent_id   = aws_api_gateway_resource.api.id
  path_part   = "relay"
}

resource "aws_api_gateway_resource" "integrations" {
  rest_api_id = aws_api_gateway_rest_api.relay_api.id
  parent_id   = aws_api_gateway_resource.api.id
  path_part   = "integrations"
}

resource "aws_api_gateway_resource" "stats" {
  rest_api_id = aws_api_gateway_rest_api.relay_api.id
  parent_id   = aws_api_gateway_resource.api.id
  path_part   = "stats"
}

# /api/relay — POST + OPTIONS
resource "aws_api_gateway_method" "relay_post" {
  rest_api_id   = aws_api_gateway_rest_api.relay_api.id
  resource_id   = aws_api_gateway_resource.relay.id
  http_method   = "POST"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "relay_options" {
  rest_api_id   = aws_api_gateway_rest_api.relay_api.id
  resource_id   = aws_api_gateway_resource.relay.id
  http_method   = "OPTIONS"
  authorization = "NONE"
}

# /api/integrations — GET + OPTIONS
resource "aws_api_gateway_method" "integrations_get" {
  rest_api_id   = aws_api_gateway_rest_api.relay_api.id
  resource_id   = aws_api_gateway_resource.integrations.id
  http_method   = "GET"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "integrations_options" {
  rest_api_id   = aws_api_gateway_rest_api.relay_api.id
  resource_id   = aws_api_gateway_resource.integrations.id
  http_method   = "OPTIONS"
  authorization = "NONE"
}

# /api/stats — GET + OPTIONS
resource "aws_api_gateway_method" "stats_get" {
  rest_api_id   = aws_api_gateway_rest_api.relay_api.id
  resource_id   = aws_api_gateway_resource.stats.id
  http_method   = "GET"
  authorization = "NONE"
}

resource "aws_api_gateway_method" "stats_options" {
  rest_api_id   = aws_api_gateway_rest_api.relay_api.id
  resource_id   = aws_api_gateway_resource.stats.id
  http_method   = "OPTIONS"
  authorization = "NONE"
}

# Lambda integrations
resource "aws_api_gateway_integration" "relay_integration" {
  rest_api_id             = aws_api_gateway_rest_api.relay_api.id
  resource_id             = aws_api_gateway_resource.relay.id
  http_method             = aws_api_gateway_method.relay_post.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.relay_api.invoke_arn
}

resource "aws_api_gateway_integration" "relay_options_integration" {
  rest_api_id             = aws_api_gateway_rest_api.relay_api.id
  resource_id             = aws_api_gateway_resource.relay.id
  http_method             = aws_api_gateway_method.relay_options.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.relay_api.invoke_arn
}

resource "aws_api_gateway_integration" "integrations_integration" {
  rest_api_id             = aws_api_gateway_rest_api.relay_api.id
  resource_id             = aws_api_gateway_resource.integrations.id
  http_method             = aws_api_gateway_method.integrations_get.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.relay_api.invoke_arn
}

resource "aws_api_gateway_integration" "integrations_options_integration" {
  rest_api_id             = aws_api_gateway_rest_api.relay_api.id
  resource_id             = aws_api_gateway_resource.integrations.id
  http_method             = aws_api_gateway_method.integrations_options.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.relay_api.invoke_arn
}

resource "aws_api_gateway_integration" "stats_integration" {
  rest_api_id             = aws_api_gateway_rest_api.relay_api.id
  resource_id             = aws_api_gateway_resource.stats.id
  http_method             = aws_api_gateway_method.stats_get.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.relay_api.invoke_arn
}

resource "aws_api_gateway_integration" "stats_options_integration" {
  rest_api_id             = aws_api_gateway_rest_api.relay_api.id
  resource_id             = aws_api_gateway_resource.stats.id
  http_method             = aws_api_gateway_method.stats_options.http_method
  integration_http_method = "POST"
  type                    = "AWS_PROXY"
  uri                     = aws_lambda_function.relay_api.invoke_arn
}

resource "aws_api_gateway_deployment" "relay_deployment" {
  rest_api_id = aws_api_gateway_rest_api.relay_api.id

  triggers = {
    redeploy = sha1(jsonencode([
      aws_api_gateway_resource.relay.id,
      aws_api_gateway_resource.integrations.id,
      aws_api_gateway_resource.stats.id,
      aws_api_gateway_method.relay_post.id,
      aws_api_gateway_method.relay_options.id,
      aws_api_gateway_method.integrations_get.id,
      aws_api_gateway_method.integrations_options.id,
      aws_api_gateway_method.stats_get.id,
      aws_api_gateway_method.stats_options.id,
      aws_api_gateway_integration.relay_integration.id,
      aws_api_gateway_integration.relay_options_integration.id,
      aws_api_gateway_integration.integrations_integration.id,
      aws_api_gateway_integration.integrations_options_integration.id,
      aws_api_gateway_integration.stats_integration.id,
      aws_api_gateway_integration.stats_options_integration.id,
    ]))
  }

  lifecycle { create_before_destroy = true }
}

resource "aws_api_gateway_stage" "prod" {
  rest_api_id   = aws_api_gateway_rest_api.relay_api.id
  deployment_id = aws_api_gateway_deployment.relay_deployment.id
  stage_name    = "prod"
}

resource "aws_lambda_permission" "allow_apigw" {
  statement_id  = "AllowExecutionFromApiGateway"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.relay_api.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.relay_api.execution_arn}/*/*"
}

# ── Outputs ───────────────────────────────────────────────────────────────────
output "api_base_url" {
  value       = "http://localhost:4566/restapis/${aws_api_gateway_rest_api.relay_api.id}/${aws_api_gateway_stage.prod.stage_name}/_user_request_"
  description = "Base API Gateway URL for the browser and curl."
}

output "relay_endpoint" {
  value       = "http://localhost:4566/restapis/${aws_api_gateway_rest_api.relay_api.id}/${aws_api_gateway_stage.prod.stage_name}/_user_request_/api/relay"
  description = "Vulnerable relay endpoint (POST)."
}

output "app_role_arn" {
  value       = aws_iam_role.relay_app_role.arn
  description = "App role whose credentials are exposed via mock IMDS."
}

output "data_role_arn" {
  value       = aws_iam_role.relay_data_role.arn
  description = "Privileged data role assumable from relay-app-role."
}

output "public_bucket" {
  value       = aws_s3_bucket.relay_assets.id
  description = "Publicly readable S3 bucket (contains recon breadcrumbs)."
}

output "private_bucket" {
  value       = aws_s3_bucket.confidential.id
  description = "Private S3 bucket (only relay-data-role can read)."
}

output "secret_arn" {
  value       = aws_secretsmanager_secret.master_credentials.arn
  description = "Secrets Manager ARN for the production master credentials."
}
