terraform {
  required_version = ">= 1.5.0"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 5.0" }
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
    sns = "http://localhost:4566"
    sqs = "http://localhost:4566"
  }
}

# ── SNS Topics ──────────────────────────────────────────────────────────────

resource "aws_sns_topic" "orders" {
  name = "fintrust-orders-topic"

  tags = {
    Name = "fintrust-orders-topic"
    Team = "platform"
  }
}

resource "aws_sns_topic" "payments" {
  name = "fintrust-payments-topic"

  tags = {
    Team = "finance"
  }
}

resource "aws_sns_topic" "alerts" {
  name = "fintrust-alerts-topic"

  tags = {
    Team = "ops"
  }
}

# ── SQS Dead Letter Queues ──────────────────────────────────────────────────

resource "aws_sqs_queue" "orders_dlq" {
  name                      = "orders-dlq"
  message_retention_seconds = 1209600
}

resource "aws_sqs_queue" "payments_dlq" {
  name = "payments-dlq"
}

# ── SQS Queues ──────────────────────────────────────────────────────────────

resource "aws_sqs_queue" "orders_processing" {
  name                       = "orders-processing-queue"
  visibility_timeout_seconds = 30

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.orders_dlq.arn
    maxReceiveCount     = 3
  })
}

resource "aws_sqs_queue" "orders_audit" {
  name                       = "orders-audit-queue"
  visibility_timeout_seconds = 60
}

resource "aws_sqs_queue" "payments" {
  name = "payments-queue"

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.payments_dlq.arn
    maxReceiveCount     = 5
  })
}

resource "aws_sqs_queue" "high_priority" {
  name = "high-priority-queue"
}

resource "aws_sqs_queue" "low_priority" {
  name = "low-priority-queue"
}

resource "aws_sqs_queue" "batch_jobs" {
  name                       = "fintrust-batch-jobs"
  visibility_timeout_seconds = 300
}

resource "aws_sqs_queue" "tasks_fifo" {
  name                        = "fintrust-tasks.fifo"
  fifo_queue                  = true
  content_based_deduplication = true
}

# ── SQS Queue Policies (allow SNS to send) ──────────────────────────────────

resource "aws_sqs_queue_policy" "orders_processing" {
  queue_url = aws_sqs_queue.orders_processing.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowSNSOrders"
        Effect    = "Allow"
        Principal = { Service = "sns.amazonaws.com" }
        Action    = "sqs:SendMessage"
        Resource  = aws_sqs_queue.orders_processing.arn
        Condition = {
          ArnEquals = {
            "aws:SourceArn" = aws_sns_topic.orders.arn
          }
        }
      }
    ]
  })
}

resource "aws_sqs_queue_policy" "orders_audit" {
  queue_url = aws_sqs_queue.orders_audit.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowSNSOrdersAudit"
        Effect    = "Allow"
        Principal = { Service = "sns.amazonaws.com" }
        Action    = "sqs:SendMessage"
        Resource  = aws_sqs_queue.orders_audit.arn
        Condition = {
          ArnEquals = {
            "aws:SourceArn" = aws_sns_topic.orders.arn
          }
        }
      }
    ]
  })
}

resource "aws_sqs_queue_policy" "payments" {
  queue_url = aws_sqs_queue.payments.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowSNSPayments"
        Effect    = "Allow"
        Principal = { Service = "sns.amazonaws.com" }
        Action    = "sqs:SendMessage"
        Resource  = aws_sqs_queue.payments.arn
        Condition = {
          ArnEquals = {
            "aws:SourceArn" = aws_sns_topic.payments.arn
          }
        }
      }
    ]
  })
}

resource "aws_sqs_queue_policy" "high_priority" {
  queue_url = aws_sqs_queue.high_priority.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowSNSAlerts"
        Effect    = "Allow"
        Principal = { Service = "sns.amazonaws.com" }
        Action    = "sqs:SendMessage"
        Resource  = aws_sqs_queue.high_priority.arn
        Condition = {
          ArnEquals = {
            "aws:SourceArn" = aws_sns_topic.alerts.arn
          }
        }
      }
    ]
  })
}

resource "aws_sqs_queue_policy" "low_priority" {
  queue_url = aws_sqs_queue.low_priority.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AllowSNSAlerts"
        Effect    = "Allow"
        Principal = { Service = "sns.amazonaws.com" }
        Action    = "sqs:SendMessage"
        Resource  = aws_sqs_queue.low_priority.arn
        Condition = {
          ArnEquals = {
            "aws:SourceArn" = aws_sns_topic.alerts.arn
          }
        }
      }
    ]
  })
}

# ── SNS Subscriptions ────────────────────────────────────────────────────────

# orders-topic → orders-processing-queue (all messages)
resource "aws_sns_topic_subscription" "orders_to_processing" {
  topic_arn = aws_sns_topic.orders.arn
  protocol  = "sqs"
  endpoint  = aws_sqs_queue.orders_processing.arn
}

# orders-topic → orders-audit-queue (fan-out)
resource "aws_sns_topic_subscription" "orders_to_audit" {
  topic_arn = aws_sns_topic.orders.arn
  protocol  = "sqs"
  endpoint  = aws_sqs_queue.orders_audit.arn
}

# payments-topic → payments-queue
resource "aws_sns_topic_subscription" "payments_to_queue" {
  topic_arn = aws_sns_topic.payments.arn
  protocol  = "sqs"
  endpoint  = aws_sqs_queue.payments.arn
}

# alerts-topic → high-priority-queue (filter: severity = HIGH or CRITICAL)
resource "aws_sns_topic_subscription" "alerts_to_high_priority" {
  topic_arn     = aws_sns_topic.alerts.arn
  protocol      = "sqs"
  endpoint      = aws_sqs_queue.high_priority.arn
  filter_policy = jsonencode({ severity = ["HIGH", "CRITICAL"] })
}

# alerts-topic → low-priority-queue (filter: severity = LOW or MEDIUM)
resource "aws_sns_topic_subscription" "alerts_to_low_priority" {
  topic_arn     = aws_sns_topic.alerts.arn
  protocol      = "sqs"
  endpoint      = aws_sqs_queue.low_priority.arn
  filter_policy = jsonencode({ severity = ["LOW", "MEDIUM"] })
}

# ── Outputs ──────────────────────────────────────────────────────────────────

output "orders_topic_arn" {
  value = aws_sns_topic.orders.arn
}

output "payments_topic_arn" {
  value = aws_sns_topic.payments.arn
}

output "alerts_topic_arn" {
  value = aws_sns_topic.alerts.arn
}

output "orders_processing_queue_url" {
  value = aws_sqs_queue.orders_processing.id
}

output "orders_audit_queue_url" {
  value = aws_sqs_queue.orders_audit.id
}

output "payments_queue_url" {
  value = aws_sqs_queue.payments.id
}

output "high_priority_queue_url" {
  value = aws_sqs_queue.high_priority.id
}

output "low_priority_queue_url" {
  value = aws_sqs_queue.low_priority.id
}

output "orders_dlq_url" {
  value = aws_sqs_queue.orders_dlq.id
}

output "payments_dlq_url" {
  value = aws_sqs_queue.payments_dlq.id
}

output "batch_jobs_queue_url" {
  value = aws_sqs_queue.batch_jobs.id
}

output "tasks_fifo_queue_url" {
  value = aws_sqs_queue.tasks_fifo.id
}
