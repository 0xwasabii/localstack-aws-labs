terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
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
    iam = "http://localhost:4566"
    s3  = "http://localhost:4566"
    sts = "http://localhost:4566"
  }
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# IAM — Custom Managed Policies
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_iam_policy" "fintrust_s3_read" {
  name        = "FinTrustS3ReadPolicy"
  description = "Read-only access to FinTrust S3 buckets"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:GetObject", "s3:ListBucket"]
      Resource = [
        "arn:aws:s3:::arena-*",
        "arn:aws:s3:::arena-*/*"
      ]
    }]
  })
}

resource "aws_iam_policy" "fintrust_ec2_read" {
  name        = "FinTrustEC2ReadPolicy"
  description = "Read-only EC2 access for ops team"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ec2:Describe*", "ec2:List*"]
      Resource = "*"
    }]
  })
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# IAM — Groups
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_iam_group" "developers" {
  name = "developers"
}

resource "aws_iam_group_policy" "developers_inline" {
  name  = "developers-inline-policy"
  group = aws_iam_group.developers.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:ListAllMyBuckets", "s3:GetBucketLocation"]
      Resource = "*"
    }]
  })
}

resource "aws_iam_group_policy_attachment" "developers_s3_read" {
  group      = aws_iam_group.developers.name
  policy_arn = aws_iam_policy.fintrust_s3_read.arn
}

resource "aws_iam_group" "ops" {
  name = "ops"
}

resource "aws_iam_group_policy" "ops_inline" {
  name  = "ops-inline-policy"
  group = aws_iam_group.ops.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ec2:Describe*", "cloudwatch:GetMetricData"]
      Resource = "*"
    }]
  })
}

resource "aws_iam_group_policy_attachment" "ops_ec2_read" {
  group      = aws_iam_group.ops.name
  policy_arn = aws_iam_policy.fintrust_ec2_read.arn
}

resource "aws_iam_group" "admins" {
  name = "admins"
}

resource "aws_iam_group_policy_attachment" "admins_admin" {
  group      = aws_iam_group.admins.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# IAM — Users
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

# alice — developers group | inline policy + attached managed policy | SSH key (seed) | login profile (seed) | access key
resource "aws_iam_user" "alice" {
  name = "alice"
}

resource "aws_iam_user_policy" "alice_inline" {
  name = "alice-s3-write"
  user = aws_iam_user.alice.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:PutObject", "s3:DeleteObject"]
      Resource = "arn:aws:s3:::arena-public-docs/*"
    }]
  })
}

resource "aws_iam_user_policy_attachment" "alice_s3_read" {
  user       = aws_iam_user.alice.name
  policy_arn = aws_iam_policy.fintrust_s3_read.arn
}

resource "aws_iam_user_group_membership" "alice_groups" {
  user   = aws_iam_user.alice.name
  groups = [aws_iam_group.developers.name]
}

resource "aws_iam_access_key" "alice_key" {
  user = aws_iam_user.alice.name
}

# bob — developers + ops groups | attached managed policy only | SSH key (seed) | no login profile
resource "aws_iam_user" "bob" {
  name = "bob"
}

resource "aws_iam_user_policy_attachment" "bob_ec2_read" {
  user       = aws_iam_user.bob.name
  policy_arn = aws_iam_policy.fintrust_ec2_read.arn
}

resource "aws_iam_user_group_membership" "bob_groups" {
  user   = aws_iam_user.bob.name
  groups = [aws_iam_group.developers.name, aws_iam_group.ops.name]
}

# charlie — no groups | inline policy only | no SSH key | no login profile | access key
resource "aws_iam_user" "charlie" {
  name = "charlie"
}

resource "aws_iam_user_policy" "charlie_inline" {
  name = "charlie-ec2-describe"
  user = aws_iam_user.charlie.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["ec2:DescribeInstances", "ec2:DescribeRegions"]
      Resource = "*"
    }]
  })
}

resource "aws_iam_access_key" "charlie_key" {
  user = aws_iam_user.charlie.name
}

# dave — admins group | no direct policies | login profile (seed)
resource "aws_iam_user" "dave" {
  name = "dave"
}

resource "aws_iam_user_group_membership" "dave_groups" {
  user   = aws_iam_user.dave.name
  groups = [aws_iam_group.admins.name]
}

# privesc-player — standalone | all PrivEsc permissions | access key
resource "aws_iam_user" "privesc_player" {
  name = "privesc-player"
}

resource "aws_iam_user_policy" "privesc_player_policy" {
  name = "privesc-permissions"
  user = aws_iam_user.privesc_player.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "IAMEnumeration"
        Effect = "Allow"
        Action = [
          "iam:GetUser",
          "iam:GetGroup",
          "iam:GetRole",
          "iam:GetPolicy",
          "iam:GetPolicyVersion",
          "iam:GetUserPolicy",
          "iam:GetGroupPolicy",
          "iam:GetRolePolicy",
          "iam:ListUsers",
          "iam:ListGroups",
          "iam:ListRoles",
          "iam:ListPolicies",
          "iam:ListGroupsForUser",
          "iam:ListUserPolicies",
          "iam:ListGroupPolicies",
          "iam:ListRolePolicies",
          "iam:ListAttachedUserPolicies",
          "iam:ListAttachedGroupPolicies",
          "iam:ListAttachedRolePolicies",
          "iam:ListAccessKeys",
          "iam:ListSSHPublicKeys",
          "iam:GetSSHPublicKey",
          "iam:GetLoginProfile"
        ]
        Resource = "*"
      },
      {
        Sid    = "PrivEscActions"
        Effect = "Allow"
        Action = [
          "iam:PutGroupPolicy",
          "iam:PutRolePolicy",
          "iam:PutUserPolicy",
          "iam:AttachGroupPolicy",
          "iam:AttachRolePolicy",
          "iam:AttachUserPolicy",
          "iam:CreatePolicyVersion",
          "iam:AddUserToGroup",
          "iam:CreateLoginProfile",
          "iam:UpdateLoginProfile",
          "iam:CreateAccessKey"
        ]
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_access_key" "privesc_player_key" {
  user = aws_iam_user.privesc_player.name
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# IAM — Roles
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_iam_role" "webapp_service_role" {
  name = "WebAppServiceRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = ["lambda.amazonaws.com", "ec2.amazonaws.com"] }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "webapp_inline" {
  name = "webapp-s3-policy"
  role = aws_iam_role.webapp_service_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = ["s3:GetObject", "s3:ListBucket", "s3:PutObject"]
      Resource = [
        "arn:aws:s3:::arena-public-docs",
        "arn:aws:s3:::arena-public-docs/*"
      ]
    }]
  })
}

resource "aws_iam_role_policy_attachment" "webapp_dynamodb_read" {
  role       = aws_iam_role.webapp_service_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonDynamoDBReadOnlyAccess"
}

resource "aws_iam_role" "data_pipeline_role" {
  name = "DataPipelineRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "data_pipeline_inline" {
  name = "pipeline-s3-policy"
  role = aws_iam_role.data_pipeline_role.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Action = ["s3:GetObject", "s3:ListBucket"]
        Resource = [
          "arn:aws:s3:::arena-internal-config",
          "arn:aws:s3:::arena-internal-config/*"
        ]
      },
      {
        Effect   = "Allow"
        Action   = ["s3:PutObject"]
        Resource = "arn:aws:s3:::arena-archive/*"
      }
    ]
  })
}

resource "aws_iam_role" "audit_read_role" {
  name = "AuditReadRole"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::000000000000:root" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "audit_read_readonly" {
  role       = aws_iam_role.audit_read_role.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# S3 — arena-public-docs  (public-read, versioning enabled, bucket policy)
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_s3_bucket" "public_docs" {
  bucket = "arena-public-docs"
}

resource "aws_s3_bucket_versioning" "public_docs_versioning" {
  bucket = aws_s3_bucket.public_docs.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_ownership_controls" "public_docs_ownership" {
  bucket = aws_s3_bucket.public_docs.id
  rule {
    object_ownership = "BucketOwnerPreferred"
  }
}

resource "aws_s3_bucket_public_access_block" "public_docs_block" {
  bucket                  = aws_s3_bucket.public_docs.id
  block_public_acls       = false
  block_public_policy     = false
  ignore_public_acls      = false
  restrict_public_buckets = false
}

resource "aws_s3_bucket_acl" "public_docs_acl" {
  bucket = aws_s3_bucket.public_docs.id
  acl    = "public-read"

  depends_on = [
    aws_s3_bucket_ownership_controls.public_docs_ownership,
    aws_s3_bucket_public_access_block.public_docs_block
  ]
}

resource "aws_s3_bucket_policy" "public_docs_policy" {
  bucket     = aws_s3_bucket.public_docs.id
  depends_on = [aws_s3_bucket_public_access_block.public_docs_block]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "PublicGetObject"
      Effect    = "Allow"
      Principal = "*"
      Action    = "s3:GetObject"
      Resource  = "${aws_s3_bucket.public_docs.arn}/*"
    }]
  })
}

resource "aws_s3_object" "public_readme" {
  bucket       = aws_s3_bucket.public_docs.id
  key          = "readme.txt"
  content      = "FinTrust public documentation portal.\nContact: docs@fintrust.io\n"
  content_type = "text/plain"
  acl          = "public-read"
  depends_on   = [aws_s3_bucket_public_access_block.public_docs_block]
}

resource "aws_s3_object" "public_q1_report" {
  bucket       = aws_s3_bucket.public_docs.id
  key          = "reports/q1-summary.txt"
  content      = "Q1 2026 Finance Summary\nRevenue: $4.2M | Expenses: $1.8M | Net: $2.4M\n"
  content_type = "text/plain"
  acl          = "public-read"
  depends_on   = [aws_s3_bucket_public_access_block.public_docs_block]
}

resource "aws_s3_object" "public_q2_report" {
  bucket       = aws_s3_bucket.public_docs.id
  key          = "reports/q2-summary.txt"
  content      = "Q2 2026 Finance Summary\nRevenue: $5.1M | Expenses: $2.0M | Net: $3.1M\n"
  content_type = "text/plain"
  acl          = "private"
  depends_on   = [aws_s3_bucket_public_access_block.public_docs_block]
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# S3 — arena-internal-config  (private, bucket policy, no versioning)
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_s3_bucket" "internal_config" {
  bucket = "arena-internal-config"
}

resource "aws_s3_bucket_public_access_block" "internal_config_block" {
  bucket                  = aws_s3_bucket.internal_config.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_policy" "internal_config_policy" {
  bucket     = aws_s3_bucket.internal_config.id
  depends_on = [aws_s3_bucket_public_access_block.internal_config_block]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyNonSSL"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource = [
        "${aws_s3_bucket.internal_config.arn}",
        "${aws_s3_bucket.internal_config.arn}/*"
      ]
      Condition = {
        Bool = { "aws:SecureTransport" = "false" }
      }
    }]
  })
}

resource "aws_s3_object" "internal_config_json" {
  bucket  = aws_s3_bucket.internal_config.id
  key     = "config.json"
  content = jsonencode({
    env         = "production"
    db_host     = "db.internal.fintrust.io"
    db_port     = 5432
    api_version = "v2"
  })
  content_type = "application/json"
}

resource "aws_s3_object" "internal_db_creds" {
  bucket       = aws_s3_bucket.internal_config.id
  key          = "secrets/db-credentials.txt"
  content      = "DB_USER=app_user\nDB_PASS=Tr0ub4dor&3\nDB_NAME=fintrust_prod\n"
  content_type = "text/plain"
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# S3 — arena-archive  (private, no versioning, simple objects)
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_s3_bucket" "archive" {
  bucket = "arena-archive"
}

resource "aws_s3_bucket_public_access_block" "archive_block" {
  bucket                  = aws_s3_bucket.archive.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "archive_2024" {
  bucket       = aws_s3_bucket.archive.id
  key          = "archive/2024/annual-report.txt"
  content      = "FinTrust Annual Report 2024\nArchived: 2025-01-15 | Status: Final\n"
  content_type = "text/plain"
}

resource "aws_s3_object" "archive_2025_h1" {
  bucket       = aws_s3_bucket.archive.id
  key          = "archive/2025/h1-report.txt"
  content      = "FinTrust H1 2025 Report\nArchived: 2025-07-10 | Status: Final\n"
  content_type = "text/plain"
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# Outputs
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

output "alice_access_key_id" {
  value = aws_iam_access_key.alice_key.id
}

output "alice_secret_access_key" {
  value     = aws_iam_access_key.alice_key.secret
  sensitive = true
}

output "charlie_access_key_id" {
  value = aws_iam_access_key.charlie_key.id
}

output "charlie_secret_access_key" {
  value     = aws_iam_access_key.charlie_key.secret
  sensitive = true
}

output "privesc_player_access_key_id" {
  value = aws_iam_access_key.privesc_player_key.id
}

output "privesc_player_secret_access_key" {
  value     = aws_iam_access_key.privesc_player_key.secret
  sensitive = true
}

output "fintrust_s3_read_policy_arn" {
  value = aws_iam_policy.fintrust_s3_read.arn
}
