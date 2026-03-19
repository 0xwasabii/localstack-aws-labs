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
    sqs    = "http://localhost:4566"
    sts    = "http://localhost:4566"
  }
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# Archive: zip each function and layer
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

data "archive_file" "payment_processor_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/payment_processor.py"
  output_path = "${path.module}/lambda/payment_processor.zip"
}

data "archive_file" "audit_logger_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/audit_logger.py"
  output_path = "${path.module}/lambda/audit_logger.zip"
}

data "archive_file" "data_transformer_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/data_transformer.js"
  output_path = "${path.module}/lambda/data_transformer.zip"
}

data "archive_file" "report_generator_zip" {
  type        = "zip"
  source_file = "${path.module}/lambda/report_generator.py"
  output_path = "${path.module}/lambda/report_generator.zip"
}

data "archive_file" "fintrust_utils_layer_zip" {
  type        = "zip"
  source_dir  = "${path.module}/lambda/layers/fintrust_utils"
  output_path = "${path.module}/lambda/layers/fintrust_utils.zip"
}

data "archive_file" "fintrust_crypto_layer_zip" {
  type        = "zip"
  source_dir  = "${path.module}/lambda/layers/fintrust_crypto"
  output_path = "${path.module}/lambda/layers/fintrust_crypto.zip"
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# SQS Queues
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_sqs_queue" "audit_queue" {
  name                       = "fintrust-audit-queue"
  visibility_timeout_seconds = 30
  message_retention_seconds  = 86400
}

resource "aws_sqs_queue" "payment_dlq" {
  name                      = "fintrust-payment-dlq"
  message_retention_seconds = 1209600
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# Lambda Layers
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_lambda_layer_version" "fintrust_utils" {
  layer_name          = "fintrust-utils"
  filename            = data.archive_file.fintrust_utils_layer_zip.output_path
  source_code_hash    = data.archive_file.fintrust_utils_layer_zip.output_base64sha256
  compatible_runtimes = ["python3.11", "python3.10"]
  description         = "FinTrust shared utility functions (currency, validation, masking)"
}

# Misconfiguration: layer is publicly accessible to any AWS account
resource "aws_lambda_layer_version_permission" "fintrust_utils_public" {
  layer_name     = aws_lambda_layer_version.fintrust_utils.layer_name
  version_number = aws_lambda_layer_version.fintrust_utils.version
  statement_id   = "public-layer-access"
  action         = "lambda:GetLayerVersion"
  principal      = "*"
}

resource "aws_lambda_layer_version" "fintrust_crypto" {
  layer_name          = "fintrust-crypto"
  filename            = data.archive_file.fintrust_crypto_layer_zip.output_path
  source_code_hash    = data.archive_file.fintrust_crypto_layer_zip.output_base64sha256
  compatible_runtimes = ["python3.11", "python3.10"]
  description         = "FinTrust cryptographic helpers (signing, verification, key derivation)"
}

resource "aws_lambda_layer_version_permission" "fintrust_crypto_restricted" {
  layer_name     = aws_lambda_layer_version.fintrust_crypto.layer_name
  version_number = aws_lambda_layer_version.fintrust_crypto.version
  statement_id   = "same-account-only"
  action         = "lambda:GetLayerVersion"
  principal      = "000000000000"
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# IAM Roles
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_iam_role" "payment_processor_role" {
  name = "PaymentProcessorRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "payment_processor_policy" {
  name = "payment-processor-policy"
  role = aws_iam_role.payment_processor_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "*"
      },
      {
        Sid      = "OverlyBroadSQSAccess"
        Effect   = "Allow"
        Action   = ["sqs:*"]
        Resource = "*"
      },
      {
        Sid      = "OverlyBroadS3Access"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:ListBucket", "s3:DeleteObject"]
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_role" "audit_logger_role" {
  name = "AuditLoggerRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "audit_logger_policy" {
  name = "audit-logger-policy"
  role = aws_iam_role.audit_logger_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "*"
      },
      {
        Effect = "Allow"
        Action = [
          "sqs:ReceiveMessage",
          "sqs:DeleteMessage",
          "sqs:GetQueueAttributes"
        ]
        Resource = aws_sqs_queue.audit_queue.arn
      }
    ]
  })
}

resource "aws_iam_role" "data_transformer_role" {
  name = "DataTransformerRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "data_transformer_policy" {
  name = "data-transformer-policy"
  role = aws_iam_role.data_transformer_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect   = "Allow"
        Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
        Resource = "*"
      },
      {
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject"]
        Resource = "arn:aws:s3:::fintrust-transforms/*"
      }
    ]
  })
}

resource "aws_iam_role" "report_generator_role" {
  name = "ReportGeneratorRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "report_generator_policy" {
  name = "report-generator-policy"
  role = aws_iam_role.report_generator_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = "*"
    }]
  })
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# Lambda Functions
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

# payment-processor — Python, published version, uses fintrust-utils layer,
# function URL with NONE auth (misconfiguration!), resource policy, event invoke config
resource "aws_lambda_function" "payment_processor" {
  function_name    = "payment-processor"
  role             = aws_iam_role.payment_processor_role.arn
  handler          = "payment_processor.handler"
  runtime          = "python3.11"
  filename         = data.archive_file.payment_processor_zip.output_path
  source_code_hash = data.archive_file.payment_processor_zip.output_base64sha256
  timeout          = 30
  memory_size      = 256
  publish          = true
  description      = "Processes incoming payment transactions"

  layers = [aws_lambda_layer_version.fintrust_utils.arn]

  environment {
    variables = {
      ENVIRONMENT     = "production"
      PAYMENT_API_KEY = "sk_live_fintrust_51LAB5_payment_key"
      LOG_LEVEL       = "INFO"
    }
  }
}

resource "aws_lambda_alias" "payment_processor_prod" {
  name             = "prod"
  function_name    = aws_lambda_function.payment_processor.function_name
  function_version = aws_lambda_function.payment_processor.version
  description      = "Production traffic"
}

resource "aws_lambda_alias" "payment_processor_staging" {
  name             = "staging"
  function_name    = aws_lambda_function.payment_processor.function_name
  function_version = "$LATEST"
  description      = "Staging / development traffic"
}

# Function URL with no auth — anyone on the internet can invoke this
resource "aws_lambda_function_url" "payment_processor_url" {
  function_name      = aws_lambda_function.payment_processor.function_name
  authorization_type = "NONE"

  cors {
    allow_origins = ["*"]
    allow_methods = ["POST", "GET"]
  }
}

# Resource-based policy: API Gateway can invoke this function
resource "aws_lambda_permission" "payment_processor_apigw" {
  statement_id  = "AllowAPIGatewayInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.payment_processor.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "arn:aws:execute-api:us-east-1:000000000000:*/prod/POST/payments"
}

# Event invoke config: on failure send to DLQ
resource "aws_lambda_function_event_invoke_config" "payment_processor_invoke_config" {
  function_name                = aws_lambda_function.payment_processor.function_name
  maximum_retry_attempts       = 2
  maximum_event_age_in_seconds = 3600

  destination_config {
    on_failure {
      destination = aws_sqs_queue.payment_dlq.arn
    }
  }
}

# audit-logger — Python, SQS event source, function URL with AWS_IAM auth, event invoke config
resource "aws_lambda_function" "audit_logger" {
  function_name    = "audit-logger"
  role             = aws_iam_role.audit_logger_role.arn
  handler          = "audit_logger.handler"
  runtime          = "python3.11"
  filename         = data.archive_file.audit_logger_zip.output_path
  source_code_hash = data.archive_file.audit_logger_zip.output_base64sha256
  timeout          = 60
  memory_size      = 128
  description      = "Consumes audit events from SQS and writes structured logs"

  environment {
    variables = {
      LOG_LEVEL   = "DEBUG"
      ENVIRONMENT = "production"
    }
  }
}

resource "aws_lambda_function_url" "audit_logger_url" {
  function_name      = aws_lambda_function.audit_logger.function_name
  authorization_type = "AWS_IAM"
}

resource "aws_lambda_event_source_mapping" "audit_logger_sqs" {
  event_source_arn = aws_sqs_queue.audit_queue.arn
  function_name    = aws_lambda_function.audit_logger.function_name
  batch_size       = 10
  enabled          = true
}

resource "aws_lambda_function_event_invoke_config" "audit_logger_invoke_config" {
  function_name          = aws_lambda_function.audit_logger.function_name
  maximum_retry_attempts = 0

  destination_config {
    on_success {
      destination = aws_sqs_queue.audit_queue.arn
    }
    on_failure {
      destination = aws_sqs_queue.payment_dlq.arn
    }
  }
}

# data-transformer — Node.js 18, uses fintrust-crypto layer, resource policy
resource "aws_lambda_function" "data_transformer" {
  function_name    = "data-transformer"
  role             = aws_iam_role.data_transformer_role.arn
  handler          = "data_transformer.handler"
  runtime          = "nodejs18.x"
  filename         = data.archive_file.data_transformer_zip.output_path
  source_code_hash = data.archive_file.data_transformer_zip.output_base64sha256
  timeout          = 15
  memory_size      = 512
  description      = "Transforms and normalises incoming data payloads"

  layers = [aws_lambda_layer_version.fintrust_crypto.arn]

  environment {
    variables = {
      TRANSFORM_MODE = "normalise"
      ENVIRONMENT    = "production"
    }
  }
}

# Resource-based policy: allows a specific internal service account to invoke
resource "aws_lambda_permission" "data_transformer_internal" {
  statement_id  = "AllowInternalServiceInvoke"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.data_transformer.function_name
  principal     = "arn:aws:iam::000000000000:role/DataPipelineRole"
}

# report-generator — Python, minimal config, used for create/edit practice
resource "aws_lambda_function" "report_generator" {
  function_name    = "report-generator"
  role             = aws_iam_role.report_generator_role.arn
  handler          = "report_generator.handler"
  runtime          = "python3.11"
  filename         = data.archive_file.report_generator_zip.output_path
  source_code_hash = data.archive_file.report_generator_zip.output_base64sha256
  timeout          = 60
  memory_size      = 128
  description      = "Generates scheduled finance reports"

  environment {
    variables = {
      REPORT_FORMAT = "json"
      OUTPUT_BUCKET = "fintrust-reports"
      ENVIRONMENT   = "production"
    }
  }
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# Outputs
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

output "payment_processor_function_url" {
  value = aws_lambda_function_url.payment_processor_url.function_url
}

output "audit_logger_function_url" {
  value = aws_lambda_function_url.audit_logger_url.function_url
}

output "fintrust_utils_layer_arn" {
  value = aws_lambda_layer_version.fintrust_utils.arn
}

output "fintrust_crypto_layer_arn" {
  value = aws_lambda_layer_version.fintrust_crypto.arn
}

output "report_generator_role_arn" {
  value = aws_iam_role.report_generator_role.arn
}

output "payment_dlq_arn" {
  value = aws_sqs_queue.payment_dlq.arn
}
