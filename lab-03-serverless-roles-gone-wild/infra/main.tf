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

  endpoints {
    iam    = "http://localhost:4566"
    lambda = "http://localhost:4566"
    sts    = "http://localhost:4566"
  }
}

data "archive_file" "payroll_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/payroll_handler.py"
  output_path = "${path.module}/lambda/payroll_handler.zip"
}

# ── Service account: dev-user ─────────────────────────────────────────────────
# Credentials are stored in the payroll-processor Lambda environment variables.
# This user has PassRole access to FinTrustCIPipelineRole.

resource "aws_iam_user" "dev_user" {
  name = "dev-user"
}

resource "aws_iam_access_key" "dev_user_key" {
  user = aws_iam_user.dev_user.name
}

resource "aws_iam_user_policy" "dev_user_policy" {
  name = "dev-user-policy"
  user = aws_iam_user.dev_user.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "LambdaDeploy"
        Effect = "Allow"
        Action = [
          "lambda:CreateFunction",
          "lambda:InvokeFunction"
        ]
        Resource = "*"
      },
      {
        Sid      = "PassRoleToPipeline"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = aws_iam_role.ci_pipeline_role.arn
      },
      {
        Sid    = "SelfEnumeration"
        Effect = "Allow"
        Action = [
          "iam:GetUserPolicy",
          "iam:ListUserPolicies",
          "iam:GetRolePolicy",
          "iam:ListRolePolicies"
        ]
        Resource = "*"
      }
    ]
  })
}

# ── FinTrustCIPipelineRole ─────────────────────────────────────────────────────
# Lambda execution role that dev-user is allowed to pass.
# Has iam:AttachUserPolicy — the privilege escalation primitive.

resource "aws_iam_role" "ci_pipeline_role" {
  name = "FinTrustCIPipelineRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "ci_pipeline_policy" {
  name = "pipeline-iam-policy"
  role = aws_iam_role.ci_pipeline_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["iam:AttachUserPolicy"]
      Resource = "*"
    }]
  })
}

# ── FinTrustAppServiceRole ─────────────────────────────────────────────────────
# Lambda execution role that dev-deploy is allowed to pass.
# Has lambda:GetFunctionConfiguration — allows a Lambda to read environment
# variables of any function in the account.

resource "aws_iam_role" "app_service_role" {
  name = "FinTrustAppServiceRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "app_service_policy" {
  name = "function-config-read"
  role = aws_iam_role.app_service_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["lambda:GetFunctionConfiguration"]
      Resource = "*"
    }]
  })
}

# ── payroll-processor Lambda ──────────────────────────────────────────────────
# Existing internal Lambda. Stores dev-user service account credentials
# in environment variables alongside legitimate config.

resource "aws_iam_role" "payroll_lambda_role" {
  name = "PayrollLambdaRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_lambda_function" "payroll_processor" {
  function_name    = "payroll-processor"
  role             = aws_iam_role.payroll_lambda_role.arn
  handler          = "payroll_handler.handler"
  runtime          = "python3.11"
  filename         = data.archive_file.payroll_zip.output_path
  source_code_hash = data.archive_file.payroll_zip.output_base64sha256
  timeout          = 30

  environment {
    variables = {
      APP_ENV                = "production"
      PAYROLL_CYCLE          = "monthly"
      DB_HOST                = "db.internal.fintrust.io"
      REPORT_OUTPUT_PREFIX   = "payroll/reports"
      SERVICE_ACCOUNT_KEY_ID = aws_iam_access_key.dev_user_key.id
      SERVICE_ACCOUNT_SECRET = aws_iam_access_key.dev_user_key.secret
    }
  }
}

# ── Low-privilege CI user: dev-deploy ─────────────────────────────────────────
# Credentials are provided to the attacker at lab start.
# PassRole is scoped to FinTrustAppServiceRole only.

resource "aws_iam_user" "dev_deploy" {
  name = "dev-deploy"
}

resource "aws_iam_access_key" "dev_deploy_key" {
  user = aws_iam_user.dev_deploy.name
}

resource "aws_iam_user_policy" "dev_deploy_policy" {
  name = "dev-deploy-policy"
  user = aws_iam_user.dev_deploy.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "LambdaDeploy"
        Effect = "Allow"
        Action = [
          "lambda:CreateFunction",
          "lambda:InvokeFunction",
          "lambda:ListFunctions"
        ]
        Resource = "*"
      },
      {
        Sid      = "PassRoleToAppService"
        Effect   = "Allow"
        Action   = "iam:PassRole"
        Resource = aws_iam_role.app_service_role.arn
      },
      {
        Sid    = "SelfEnumeration"
        Effect = "Allow"
        Action = [
          "iam:GetUserPolicy",
          "iam:ListUserPolicies",
          "iam:GetRolePolicy",
          "iam:ListRolePolicies"
        ]
        Resource = "*"
      }
    ]
  })
}

# ── Outputs ───────────────────────────────────────────────────────────────────

output "target_username" {
  value = aws_iam_user.dev_deploy.name
}

output "access_key_id" {
  value = aws_iam_access_key.dev_deploy_key.id
}

output "secret_access_key" {
  value     = aws_iam_access_key.dev_deploy_key.secret
  sensitive = true
}
