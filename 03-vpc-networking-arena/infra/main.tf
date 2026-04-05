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

  endpoints {
    ec2 = "http://localhost:4566"
  }
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# VPCs — Two VPCs: main (fintrust-main-vpc) and partner (fintrust-partner-vpc)
# The main VPC has DNS hostnames enabled; the partner VPC does not (intentional
# difference for comparison exercises).
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_vpc" "main" {
  cidr_block           = "10.0.0.0/16"
  enable_dns_hostnames = true
  enable_dns_support   = true

  tags = {
    Name        = "fintrust-main-vpc"
    Environment = "production"
    Team        = "platform"
  }
}

resource "aws_vpc" "partner" {
  cidr_block           = "172.16.0.0/16"
  enable_dns_hostnames = false # intentionally disabled — compare with main vpc
  enable_dns_support   = true

  tags = {
    Name        = "fintrust-partner-vpc"
    Environment = "partner"
    Team        = "partnerships"
  }
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# Subnets — Five subnets across the two VPCs
# Main VPC: two public web subnets (different AZs), one private app, one private DB
# Partner VPC: one subnet in us-east-1a
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_subnet" "public_web_1a" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.1.0/24"
  availability_zone       = "us-east-1a"
  map_public_ip_on_launch = true

  tags = {
    Name = "public-web-subnet-1a"
    Tier = "public"
  }
}

resource "aws_subnet" "public_web_1b" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.2.0/24"
  availability_zone       = "us-east-1b"
  map_public_ip_on_launch = true

  tags = {
    Name = "public-web-subnet-1b"
    Tier = "public"
  }
}

resource "aws_subnet" "private_app" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.10.0/24"
  availability_zone       = "us-east-1a"
  map_public_ip_on_launch = false

  tags = {
    Name = "private-app-subnet"
    Tier = "private"
  }
}

resource "aws_subnet" "private_db" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = "10.0.20.0/24"
  availability_zone       = "us-east-1a"
  map_public_ip_on_launch = false

  tags = {
    Name = "private-db-subnet"
    Tier = "private"
  }
}

resource "aws_subnet" "partner_1a" {
  vpc_id            = aws_vpc.partner.id
  cidr_block        = "172.16.1.0/24"
  availability_zone = "us-east-1a"

  tags = {
    Name = "partner-subnet-1a"
    Tier = "private"
  }
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# Internet Gateway — attached to main VPC only
# The partner VPC has no IGW — it is entirely private and reachable only via
# the VPC peering connection.
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_internet_gateway" "main_igw" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "fintrust-igw"
  }
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# VPC Peering — bidirectional connection between main and partner VPCs
# auto_accept=true so LocalStack immediately accepts the request without a
# separate accepter resource.
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_vpc_peering_connection" "main_to_partner" {
  vpc_id      = aws_vpc.main.id
  peer_vpc_id = aws_vpc.partner.id
  auto_accept = true

  tags = {
    Name = "fintrust-main-to-partner"
  }
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# Route Tables
# public-rt      — main VPC, 0.0.0.0/0 → IGW + peering route; used by public subnets
# private-app-rt — main VPC, local only; used by private-app-subnet
# private-db-rt  — main VPC, local only; used by private-db-subnet
# partner-rt     — partner VPC, 10.0.0.0/16 → peering; used by partner-subnet-1a
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_route_table" "public_rt" {
  vpc_id = aws_vpc.main.id

  # Default internet route — makes this a public route table
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main_igw.id
  }

  # Peering route to partner VPC CIDR
  route {
    cidr_block                = "172.16.0.0/16"
    vpc_peering_connection_id = aws_vpc_peering_connection.main_to_partner.id
  }

  tags = {
    Name = "public-rt"
  }
}

resource "aws_route_table_association" "public_1a" {
  subnet_id      = aws_subnet.public_web_1a.id
  route_table_id = aws_route_table.public_rt.id
}

resource "aws_route_table_association" "public_1b" {
  subnet_id      = aws_subnet.public_web_1b.id
  route_table_id = aws_route_table.public_rt.id
}

resource "aws_route_table" "private_app_rt" {
  vpc_id = aws_vpc.main.id

  # No explicit routes — only local VPC traffic (10.0.0.0/16) is allowed.
  # The VPC endpoint route will be automatically added when the endpoint is created.

  tags = {
    Name = "private-app-rt"
  }
}

resource "aws_route_table_association" "private_app" {
  subnet_id      = aws_subnet.private_app.id
  route_table_id = aws_route_table.private_app_rt.id
}

resource "aws_route_table" "private_db_rt" {
  vpc_id = aws_vpc.main.id

  # No explicit routes — only local VPC traffic allowed.
  # The VPC endpoint route will be automatically added when the endpoint is created.

  tags = {
    Name = "private-db-rt"
  }
}

resource "aws_route_table_association" "private_db" {
  subnet_id      = aws_subnet.private_db.id
  route_table_id = aws_route_table.private_db_rt.id
}

resource "aws_route_table" "partner_rt" {
  vpc_id = aws_vpc.partner.id

  # Peering route back to main VPC CIDR
  route {
    cidr_block                = "10.0.0.0/16"
    vpc_peering_connection_id = aws_vpc_peering_connection.main_to_partner.id
  }

  tags = {
    Name = "partner-rt"
  }
}

resource "aws_route_table_association" "partner_1a" {
  subnet_id      = aws_subnet.partner_1a.id
  route_table_id = aws_route_table.partner_rt.id
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# Security Groups — all in main VPC
#
# web-sg     — public web tier; SSH restricted to RFC-1918 range
# app-sg     — application tier; ingress only from web-sg (SG reference)
# db-sg      — database tier; ingress only from app-sg; no egress rules (stateful)
# bastion-sg — bastion host; SSH only from a specific office CIDR
# dev-sg     — overly-permissive dev environment; tagged as warning
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_security_group" "web_sg" {
  name        = "web-sg"
  description = "Public web tier"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "HTTP from internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "HTTPS from internet"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  ingress {
    description = "SSH from internal only"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["10.0.0.0/8"]
  }

  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "web-sg"
  }
}

resource "aws_security_group" "app_sg" {
  name        = "app-sg"
  description = "Application tier"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "App port from web tier"
    from_port       = 8080
    to_port         = 8080
    protocol        = "tcp"
    security_groups = [aws_security_group.web_sg.id]
  }

  ingress {
    description     = "HTTPS from web tier"
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    security_groups = [aws_security_group.web_sg.id]
  }

  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "app-sg"
  }
}

resource "aws_security_group" "db_sg" {
  name        = "db-sg"
  description = "Database tier - PostgreSQL from app-sg only"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "PostgreSQL from app tier"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.app_sg.id]
  }

  # No egress rules — DB tier should not initiate outbound connections

  tags = {
    Name = "db-sg"
  }
}

resource "aws_security_group" "bastion_sg" {
  name        = "bastion-sg"
  description = "Bastion host - SSH from office IP only"
  vpc_id      = aws_vpc.main.id

  ingress {
    description = "SSH from office range"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = ["203.0.113.0/24"] # TEST-NET-3 — documentation range (RFC 5737)
  }

  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name = "bastion-sg"
  }
}

resource "aws_security_group" "dev_sg" {
  name        = "dev-sg"
  description = "Dev environment - DO NOT USE IN PRODUCTION"
  vpc_id      = aws_vpc.main.id

  # Intentional misconfiguration — all traffic from internet allowed
  ingress {
    description = "DANGER: all traffic from internet"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "All outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = {
    Name    = "dev-sg"
    Warning = "overly-permissive"
  }
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# Network ACL — custom NACL for private subnets
# NACLs are stateless (unlike security groups), so both inbound and outbound
# rules must be explicitly defined.  Rule evaluation is lowest-number-first.
#
# Inbound:
#   50  — DENY SSH from anywhere (explicit block before general allow)
#   100 — ALLOW ephemeral/return traffic from VPC (responses to outbound requests)
#   110 — ALLOW app port 8080 from VPC
#   120 — ALLOW PostgreSQL 5432 from VPC
#
# Outbound:
#   100 — ALLOW all traffic to VPC (responses + internal connections)
#   200 — DENY all other outbound (prevents private subnets reaching internet)
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_network_acl" "private_nacl" {
  vpc_id     = aws_vpc.main.id
  subnet_ids = [aws_subnet.private_app.id, aws_subnet.private_db.id]

  # ── Inbound rules ─────────────────────────────────────────────────────────

  # Rule 50 — explicitly deny SSH before the general allow rules
  ingress {
    rule_no    = 50
    action     = "deny"
    protocol   = "tcp"
    from_port  = 22
    to_port    = 22
    cidr_block = "0.0.0.0/0"
  }

  # Rule 100 — allow ephemeral/return traffic (responses to outbound requests)
  ingress {
    rule_no    = 100
    action     = "allow"
    protocol   = "tcp"
    from_port  = 1024
    to_port    = 65535
    cidr_block = "10.0.0.0/16"
  }

  # Rule 110 — allow app traffic on port 8080 from VPC
  ingress {
    rule_no    = 110
    action     = "allow"
    protocol   = "tcp"
    from_port  = 8080
    to_port    = 8080
    cidr_block = "10.0.0.0/16"
  }

  # Rule 120 — allow PostgreSQL from VPC
  ingress {
    rule_no    = 120
    action     = "allow"
    protocol   = "tcp"
    from_port  = 5432
    to_port    = 5432
    cidr_block = "10.0.0.0/16"
  }

  # ── Outbound rules ────────────────────────────────────────────────────────

  # Rule 100 — allow all traffic to VPC (responses + internal connections)
  egress {
    rule_no    = 100
    action     = "allow"
    protocol   = "-1"
    from_port  = 0
    to_port    = 0
    cidr_block = "10.0.0.0/16"
  }

  # Rule 200 — deny all other outbound traffic (private subnets stay private)
  egress {
    rule_no    = 200
    action     = "deny"
    protocol   = "-1"
    from_port  = 0
    to_port    = 0
    cidr_block = "0.0.0.0/0"
  }

  tags = {
    Name = "private-nacl"
  }
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# VPC Endpoint — S3 Gateway endpoint
# A Gateway endpoint adds a prefix list entry to the specified route tables so
# that S3 traffic from private subnets never leaves the AWS network.
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.us-east-1.s3"
  vpc_endpoint_type = "Gateway"

  route_table_ids = [
    aws_route_table.private_app_rt.id,
    aws_route_table.private_db_rt.id,
  ]

  tags = {
    Name = "fintrust-s3-endpoint"
  }
}

# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
# Outputs — expose resource IDs for use in start.sh and exercises
# ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━

output "main_vpc_id" {
  value = aws_vpc.main.id
}

output "partner_vpc_id" {
  value = aws_vpc.partner.id
}

output "public_subnet_1a_id" {
  value = aws_subnet.public_web_1a.id
}

output "public_subnet_1b_id" {
  value = aws_subnet.public_web_1b.id
}

output "private_app_subnet_id" {
  value = aws_subnet.private_app.id
}

output "private_db_subnet_id" {
  value = aws_subnet.private_db.id
}

output "web_sg_id" {
  value = aws_security_group.web_sg.id
}

output "app_sg_id" {
  value = aws_security_group.app_sg.id
}

output "db_sg_id" {
  value = aws_security_group.db_sg.id
}

output "bastion_sg_id" {
  value = aws_security_group.bastion_sg.id
}

output "dev_sg_id" {
  value = aws_security_group.dev_sg.id
}

output "internet_gateway_id" {
  value = aws_internet_gateway.main_igw.id
}

output "peering_connection_id" {
  value = aws_vpc_peering_connection.main_to_partner.id
}

output "s3_endpoint_id" {
  value = aws_vpc_endpoint.s3.id
}
