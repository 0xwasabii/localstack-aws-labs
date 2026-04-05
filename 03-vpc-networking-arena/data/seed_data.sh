#!/usr/bin/env bash
set -euo pipefail

echo "[seed] Adding runtime misconfiguration to dev-sg..."

# Get the dev-sg group ID by name filter
DEV_SG_ID=$(awslocal ec2 describe-security-groups \
  --filters "Name=group-name,Values=dev-sg" \
  --query "SecurityGroups[0].GroupId" \
  --output text 2>/dev/null) || true

if [ -n "$DEV_SG_ID" ] && [ "$DEV_SG_ID" != "None" ]; then
  # Add RDP rule — simulates a misconfiguration added at runtime outside of Terraform
  awslocal ec2 authorize-security-group-ingress \
    --group-id "$DEV_SG_ID" \
    --protocol tcp \
    --port 3389 \
    --cidr 0.0.0.0/0 >/dev/null 2>&1 || true
  echo "[seed]   ✓ Added RDP rule to dev-sg (port 3389 from 0.0.0.0/0)"
else
  echo "[seed]   ! Could not find dev-sg — skipping RDP rule" || true
fi

echo "[seed] Verifying environment resources..."

# Count VPCs
VPC_COUNT=$(awslocal ec2 describe-vpcs \
  --query "length(Vpcs)" \
  --output text 2>/dev/null) || VPC_COUNT="?"

# Count subnets
SUBNET_COUNT=$(awslocal ec2 describe-subnets \
  --query "length(Subnets)" \
  --output text 2>/dev/null) || SUBNET_COUNT="?"

# Count security groups (includes the default SG that AWS creates per VPC)
SG_COUNT=$(awslocal ec2 describe-security-groups \
  --query "length(SecurityGroups)" \
  --output text 2>/dev/null) || SG_COUNT="?"

# Count route tables (includes main/default route tables created automatically)
RT_COUNT=$(awslocal ec2 describe-route-tables \
  --query "length(RouteTables)" \
  --output text 2>/dev/null) || RT_COUNT="?"

# Count network ACLs (includes the default NACL created per VPC)
NACL_COUNT=$(awslocal ec2 describe-network-acls \
  --query "length(NetworkAcls)" \
  --output text 2>/dev/null) || NACL_COUNT="?"

echo "[seed]   ✓ VPCs:           $VPC_COUNT"
echo "[seed]   ✓ Subnets:        $SUBNET_COUNT"
echo "[seed]   ✓ Security Groups: $SG_COUNT  (includes default)"
echo "[seed]   ✓ Route Tables:   $RT_COUNT  (includes defaults)"
echo "[seed]   ✓ Network ACLs:   $NACL_COUNT  (includes default)"
echo "[seed] Done. VPC Networking Arena environment ready."
