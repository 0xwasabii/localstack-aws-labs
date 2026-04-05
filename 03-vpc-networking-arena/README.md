# VPC Networking Arena

**Theme:** FinTrust Network Infrastructure · **Services:** EC2 (VPC, Subnets, Security Groups, Route Tables, NACLs, VPC Peering, VPC Endpoints)
**Type:** Practice arena — enumeration commands, resource creation, security auditing

---

## Quick Start

```bash
chmod +x start.sh destroy.sh
./start.sh
```

`start.sh` prints the Main VPC ID and Partner VPC ID. All commands below use `awslocal` which automatically targets `http://localhost:4566`.

When done:

```bash
./destroy.sh
```

---

## Environment Map

### VPCs

| Name | CIDR | DNS Hostnames | DNS Support |
|------|------|---------------|-------------|
| `fintrust-main-vpc` | 10.0.0.0/16 | Enabled | Enabled |
| `fintrust-partner-vpc` | 172.16.0.0/16 | **Disabled** | Enabled |

### Subnets

| Name | VPC | CIDR | AZ | Auto-assign Public IP | Tier |
|------|-----|------|----|-----------------------|------|
| `public-web-subnet-1a` | fintrust-main-vpc | 10.0.1.0/24 | us-east-1a | Yes | public |
| `public-web-subnet-1b` | fintrust-main-vpc | 10.0.2.0/24 | us-east-1b | Yes | public |
| `private-app-subnet` | fintrust-main-vpc | 10.0.10.0/24 | us-east-1a | No | private |
| `private-db-subnet` | fintrust-main-vpc | 10.0.20.0/24 | us-east-1a | No | private |
| `partner-subnet-1a` | fintrust-partner-vpc | 172.16.1.0/24 | us-east-1a | No | private |

### Internet Gateways

| Name | VPC | State |
|------|-----|-------|
| `fintrust-igw` | fintrust-main-vpc | attached |
| *(none)* | fintrust-partner-vpc | — |

### Route Tables

| Name | VPC | Routes Summary | Associated Subnets |
|------|-----|----------------|--------------------|
| `public-rt` | fintrust-main-vpc | local, 0.0.0.0/0 → igw, 172.16.0.0/16 → pcx | public-web-subnet-1a, public-web-subnet-1b |
| `private-app-rt` | fintrust-main-vpc | local, pl-xxxxx → vpce (S3) | private-app-subnet |
| `private-db-rt` | fintrust-main-vpc | local, pl-xxxxx → vpce (S3) | private-db-subnet |
| `partner-rt` | fintrust-partner-vpc | local, 10.0.0.0/16 → pcx | partner-subnet-1a |

### Security Groups

| Name | VPC | Inbound Summary | Warning |
|------|-----|-----------------|---------|
| `web-sg` | fintrust-main-vpc | 80/tcp 0.0.0.0/0, 443/tcp 0.0.0.0/0, 22/tcp 10.0.0.0/8 | — |
| `app-sg` | fintrust-main-vpc | 8080/tcp from web-sg, 443/tcp from web-sg | — |
| `db-sg` | fintrust-main-vpc | 5432/tcp from app-sg | — |
| `bastion-sg` | fintrust-main-vpc | 22/tcp 203.0.113.0/24 | — |
| `dev-sg` | fintrust-main-vpc | ALL traffic 0.0.0.0/0, + 3389/tcp 0.0.0.0/0 (runtime-added) | Overly permissive |

### Network ACLs

| Name | VPC | Associated Subnets | Notable Rules |
|------|-----|--------------------|---------------|
| `private-nacl` | fintrust-main-vpc | private-app-subnet, private-db-subnet | Inbound: deny SSH (50), allow ephemeral 1024-65535 (100), allow 8080 (110), allow 5432 (120); Outbound: allow to VPC (100), deny all (200) |
| *(default nacl)* | fintrust-main-vpc | public-web-subnet-1a, public-web-subnet-1b | Allow all inbound/outbound |

### VPC Peering

| Name | Requester VPC | Accepter VPC | Status |
|------|---------------|--------------|--------|
| `fintrust-main-to-partner` | fintrust-main-vpc (10.0.0.0/16) | fintrust-partner-vpc (172.16.0.0/16) | active |

### VPC Endpoints

| Name | Type | Service | Route Tables |
|------|------|---------|--------------|
| `fintrust-s3-endpoint` | Gateway | com.amazonaws.us-east-1.s3 | private-app-rt, private-db-rt |

---

## Part 1: VPC Enumeration

### List all VPCs

```bash
# All VPCs with full detail
awslocal ec2 describe-vpcs

# Just the IDs, CIDRs, and Name tags
awslocal ec2 describe-vpcs \
  --query "Vpcs[].{ID:VpcId,CIDR:CidrBlock,Name:Tags[?Key=='Name']|[0].Value}"

# Formatted as a table
awslocal ec2 describe-vpcs \
  --query "Vpcs[].{ID:VpcId,CIDR:CidrBlock,Name:Tags[?Key=='Name']|[0].Value}" \
  --output table
```

### Filter by tag

```bash
# Find the main VPC by name tag
awslocal ec2 describe-vpcs \
  --filters "Name=tag:Name,Values=fintrust-main-vpc"

# Find the partner VPC
awslocal ec2 describe-vpcs \
  --filters "Name=tag:Name,Values=fintrust-partner-vpc"
```

### Store VPC IDs in variables

```bash
# Store main VPC ID for use in subsequent commands
MAIN_VPC_ID=$(awslocal ec2 describe-vpcs \
  --filters "Name=tag:Name,Values=fintrust-main-vpc" \
  --query "Vpcs[0].VpcId" \
  --output text)
echo "Main VPC: $MAIN_VPC_ID"

PARTNER_VPC_ID=$(awslocal ec2 describe-vpcs \
  --filters "Name=tag:Name,Values=fintrust-partner-vpc" \
  --query "Vpcs[0].VpcId" \
  --output text)
echo "Partner VPC: $PARTNER_VPC_ID"
```

### Check DNS attributes

```bash
# Check whether DNS hostnames are enabled (main VPC: true, partner VPC: false)
awslocal ec2 describe-vpc-attribute \
  --vpc-id "$MAIN_VPC_ID" \
  --attribute enableDnsHostnames

awslocal ec2 describe-vpc-attribute \
  --vpc-id "$PARTNER_VPC_ID" \
  --attribute enableDnsHostnames

# Check DNS resolution support
awslocal ec2 describe-vpc-attribute \
  --vpc-id "$MAIN_VPC_ID" \
  --attribute enableDnsSupport

awslocal ec2 describe-vpc-attribute \
  --vpc-id "$PARTNER_VPC_ID" \
  --attribute enableDnsSupport
```

### List availability zones

```bash
awslocal ec2 describe-availability-zones

# Just the zone names
awslocal ec2 describe-availability-zones \
  --query "AvailabilityZones[].ZoneName"
```

### Find the default VPC

```bash
# Every region has a default VPC — filter by isDefault
awslocal ec2 describe-vpcs \
  --filters "Name=isDefault,Values=true" \
  --query "Vpcs[].{ID:VpcId,CIDR:CidrBlock}"
```

---

## Part 2: Subnet Enumeration

### List all subnets

```bash
# All subnets with full detail
awslocal ec2 describe-subnets

# Table view: Name, CIDR, AZ, auto-public-IP flag
awslocal ec2 describe-subnets \
  --query "Subnets[].{Name:Tags[?Key=='Name']|[0].Value,CIDR:CidrBlock,AZ:AvailabilityZone,AutoPublicIP:MapPublicIpOnLaunch}" \
  --output table
```

### Filter by VPC

```bash
# Only subnets in the main VPC
awslocal ec2 describe-subnets \
  --filters "Name=vpc-id,Values=$MAIN_VPC_ID" \
  --query "Subnets[].{Name:Tags[?Key=='Name']|[0].Value,CIDR:CidrBlock,AZ:AvailabilityZone}"

# Only subnets in the partner VPC
awslocal ec2 describe-subnets \
  --filters "Name=vpc-id,Values=$PARTNER_VPC_ID"
```

### Filter by tier tag

```bash
# Public subnets only (Tier=public)
awslocal ec2 describe-subnets \
  --filters "Name=tag:Tier,Values=public" \
  --query "Subnets[].{Name:Tags[?Key=='Name']|[0].Value,CIDR:CidrBlock,AZ:AvailabilityZone,AutoPublicIP:MapPublicIpOnLaunch}"

# Private subnets only (Tier=private)
awslocal ec2 describe-subnets \
  --filters "Name=tag:Tier,Values=private" \
  --query "Subnets[].{Name:Tags[?Key=='Name']|[0].Value,CIDR:CidrBlock,AZ:AvailabilityZone}"
```

### Check auto-assign public IP setting

```bash
# Subnets that auto-assign public IPs (MapPublicIpOnLaunch=true)
awslocal ec2 describe-subnets \
  --filters "Name=map-public-ip-on-launch,Values=true" \
  --query "Subnets[].{Name:Tags[?Key=='Name']|[0].Value,CIDR:CidrBlock,AZ:AvailabilityZone}"
```

### Store subnet IDs in variables

```bash
PUBLIC_1A_ID=$(awslocal ec2 describe-subnets \
  --filters "Name=tag:Name,Values=public-web-subnet-1a" \
  --query "Subnets[0].SubnetId" --output text)

PUBLIC_1B_ID=$(awslocal ec2 describe-subnets \
  --filters "Name=tag:Name,Values=public-web-subnet-1b" \
  --query "Subnets[0].SubnetId" --output text)

PRIVATE_APP_ID=$(awslocal ec2 describe-subnets \
  --filters "Name=tag:Name,Values=private-app-subnet" \
  --query "Subnets[0].SubnetId" --output text)

PRIVATE_DB_ID=$(awslocal ec2 describe-subnets \
  --filters "Name=tag:Name,Values=private-db-subnet" \
  --query "Subnets[0].SubnetId" --output text)
```

---

## Part 3: Internet Gateways

### List all internet gateways

```bash
awslocal ec2 describe-internet-gateways

# Name, ID, and attached VPC
awslocal ec2 describe-internet-gateways \
  --query "InternetGateways[].{Name:Tags[?Key=='Name']|[0].Value,ID:InternetGatewayId,AttachedVPC:Attachments[0].VpcId}"
```

### Filter by attached VPC

```bash
# IGW attached to the main VPC (should return fintrust-igw)
awslocal ec2 describe-internet-gateways \
  --filters "Name=attachment.vpc-id,Values=$MAIN_VPC_ID"

# IGW attached to the partner VPC (should return nothing — partner has no IGW)
awslocal ec2 describe-internet-gateways \
  --filters "Name=attachment.vpc-id,Values=$PARTNER_VPC_ID"
```

### Check whether a VPC has an internet gateway

```bash
# Returns the IGW ID if attached, or empty if not
IGW_ID=$(awslocal ec2 describe-internet-gateways \
  --filters "Name=attachment.vpc-id,Values=$MAIN_VPC_ID" \
  --query "InternetGateways[0].InternetGatewayId" \
  --output text)
echo "Main VPC IGW: $IGW_ID"

PARTNER_IGW=$(awslocal ec2 describe-internet-gateways \
  --filters "Name=attachment.vpc-id,Values=$PARTNER_VPC_ID" \
  --query "InternetGateways[0].InternetGatewayId" \
  --output text)
echo "Partner VPC IGW: ${PARTNER_IGW:-None}"
```

---

## Part 4: Route Tables & Routes

### List all route tables

```bash
awslocal ec2 describe-route-tables

# Name, ID, and VPC
awslocal ec2 describe-route-tables \
  --query "RouteTables[].{Name:Tags[?Key=='Name']|[0].Value,ID:RouteTableId,VPC:VpcId}" \
  --output table
```

### Filter by VPC

```bash
# Route tables in the main VPC
awslocal ec2 describe-route-tables \
  --filters "Name=vpc-id,Values=$MAIN_VPC_ID" \
  --query "RouteTables[].{Name:Tags[?Key=='Name']|[0].Value,ID:RouteTableId}"

# Route tables in the partner VPC
awslocal ec2 describe-route-tables \
  --filters "Name=vpc-id,Values=$PARTNER_VPC_ID" \
  --query "RouteTables[].{Name:Tags[?Key=='Name']|[0].Value,ID:RouteTableId}"
```

### Filter by associated subnet

```bash
# Which route table is associated with the private-app-subnet?
awslocal ec2 describe-route-tables \
  --filters "Name=association.subnet-id,Values=$PRIVATE_APP_ID" \
  --query "RouteTables[].{Name:Tags[?Key=='Name']|[0].Value,ID:RouteTableId}"
```

### Show all routes in a route table

```bash
# Get the public-rt ID, then show all of its routes
PUBLIC_RT_ID=$(awslocal ec2 describe-route-tables \
  --filters "Name=tag:Name,Values=public-rt" \
  --query "RouteTables[0].RouteTableId" --output text)

awslocal ec2 describe-route-tables \
  --route-table-ids "$PUBLIC_RT_ID" \
  --query "RouteTables[0].Routes"

# Private app route table — includes the S3 endpoint prefix list entry
PRIVATE_APP_RT_ID=$(awslocal ec2 describe-route-tables \
  --filters "Name=tag:Name,Values=private-app-rt" \
  --query "RouteTables[0].RouteTableId" --output text)

awslocal ec2 describe-route-tables \
  --route-table-ids "$PRIVATE_APP_RT_ID" \
  --query "RouteTables[0].Routes"
```

### Identify public route tables (have 0.0.0.0/0 → igw)

```bash
# Route tables with a default internet route via an IGW
awslocal ec2 describe-route-tables \
  --query "RouteTables[?Routes[?DestinationCidrBlock=='0.0.0.0/0' && GatewayId && starts_with(GatewayId,'igw-')]].{Name:Tags[?Key=='Name']|[0].Value,ID:RouteTableId}"
```

### Identify VPC peering routes

```bash
# Route tables that contain a peering connection route
awslocal ec2 describe-route-tables \
  --query "RouteTables[?Routes[?VpcPeeringConnectionId]].{Name:Tags[?Key=='Name']|[0].Value,ID:RouteTableId,PeeringRoutes:Routes[?VpcPeeringConnectionId]}"
```

### Identify VPC endpoint routes (prefix list entries)

```bash
# Routes with a DestinationPrefixListId point to a VPC endpoint (Gateway type)
awslocal ec2 describe-route-tables \
  --query "RouteTables[?Routes[?DestinationPrefixListId]].{Name:Tags[?Key=='Name']|[0].Value,EndpointRoutes:Routes[?DestinationPrefixListId]}"
```

---

## Part 5: Security Groups

### List all security groups

```bash
awslocal ec2 describe-security-groups

# Name, ID, VPC, and description
awslocal ec2 describe-security-groups \
  --query "SecurityGroups[].{Name:GroupName,ID:GroupId,VPC:VpcId,Desc:Description}" \
  --output table
```

### Filter by VPC

```bash
awslocal ec2 describe-security-groups \
  --filters "Name=vpc-id,Values=$MAIN_VPC_ID" \
  --query "SecurityGroups[].{Name:GroupName,ID:GroupId,Description:Description}"
```

### Filter by group name

```bash
awslocal ec2 describe-security-groups \
  --filters "Name=group-name,Values=web-sg"

awslocal ec2 describe-security-groups \
  --filters "Name=group-name,Values=dev-sg"
```

### Get a specific security group by ID

```bash
WEB_SG_ID=$(awslocal ec2 describe-security-groups \
  --filters "Name=group-name,Values=web-sg" \
  --query "SecurityGroups[0].GroupId" --output text)

awslocal ec2 describe-security-groups --group-ids "$WEB_SG_ID"
```

### Query inbound and outbound rules

```bash
# Inbound rules (IpPermissions) for web-sg
awslocal ec2 describe-security-groups \
  --filters "Name=group-name,Values=web-sg" \
  --query "SecurityGroups[0].IpPermissions"

# Outbound rules (IpPermissionsEgress) for web-sg
awslocal ec2 describe-security-groups \
  --filters "Name=group-name,Values=web-sg" \
  --query "SecurityGroups[0].IpPermissionsEgress"

# Inbound rules for db-sg (should only reference app-sg, not CIDR blocks)
awslocal ec2 describe-security-groups \
  --filters "Name=group-name,Values=db-sg" \
  --query "SecurityGroups[0].IpPermissions"

# Outbound rules for db-sg (should be empty — no egress rules defined)
awslocal ec2 describe-security-groups \
  --filters "Name=group-name,Values=db-sg" \
  --query "SecurityGroups[0].IpPermissionsEgress"
```

### Show security group references (SG-to-SG rules)

```bash
# app-sg uses web-sg as the source — check UserIdGroupPairs
awslocal ec2 describe-security-groups \
  --filters "Name=group-name,Values=app-sg" \
  --query "SecurityGroups[0].IpPermissions[].{Port:FromPort,Source:UserIdGroupPairs[0].GroupId}"

# db-sg uses app-sg as the source
awslocal ec2 describe-security-groups \
  --filters "Name=group-name,Values=db-sg" \
  --query "SecurityGroups[0].IpPermissions[].{Port:FromPort,Source:UserIdGroupPairs[0].GroupId}"
```

### Use the newer describe-security-group-rules API

```bash
# List all rules for web-sg using the newer API (includes rule IDs)
awslocal ec2 describe-security-group-rules \
  --filters "Name=group-id,Values=$WEB_SG_ID"

# Just the inbound rules
awslocal ec2 describe-security-group-rules \
  --filters "Name=group-id,Values=$WEB_SG_ID" \
  --query "SecurityGroupRules[?IsEgress==\`false\`].{Port:FromPort,CIDR:CidrIpv4,Desc:Description}"
```

---

## Part 6: Network ACLs

### List all network ACLs

```bash
awslocal ec2 describe-network-acls

# Name, ID, and VPC
awslocal ec2 describe-network-acls \
  --query "NetworkAcls[].{Name:Tags[?Key=='Name']|[0].Value,ID:NetworkAclId,VPC:VpcId,IsDefault:IsDefault}" \
  --output table
```

### Filter by VPC

```bash
awslocal ec2 describe-network-acls \
  --filters "Name=vpc-id,Values=$MAIN_VPC_ID" \
  --query "NetworkAcls[].{Name:Tags[?Key=='Name']|[0].Value,ID:NetworkAclId,IsDefault:IsDefault}"
```

### Filter by associated subnet

```bash
# Which NACL is associated with the private-app-subnet?
awslocal ec2 describe-network-acls \
  --filters "Name=association.subnet-id,Values=$PRIVATE_APP_ID" \
  --query "NetworkAcls[].{Name:Tags[?Key=='Name']|[0].Value,ID:NetworkAclId}"
```

### Show rules for the custom private-nacl

```bash
NACL_ID=$(awslocal ec2 describe-network-acls \
  --filters "Name=tag:Name,Values=private-nacl" \
  --query "NetworkAcls[0].NetworkAclId" --output text)

# All entries for the private NACL (Egress=false means inbound, Egress=true means outbound)
awslocal ec2 describe-network-acls \
  --network-acl-ids "$NACL_ID" \
  --query "NetworkAcls[0].Entries"

# Inbound rules only, sorted by rule number
awslocal ec2 describe-network-acls \
  --network-acl-ids "$NACL_ID" \
  --query "sort_by(NetworkAcls[0].Entries[?Egress==\`false\`], &RuleNumber)[].{Rule:RuleNumber,Action:RuleAction,Protocol:Protocol,Ports:PortRange,CIDR:CidrBlock}"

# Outbound rules only, sorted by rule number
awslocal ec2 describe-network-acls \
  --network-acl-ids "$NACL_ID" \
  --query "sort_by(NetworkAcls[0].Entries[?Egress==\`true\`], &RuleNumber)[].{Rule:RuleNumber,Action:RuleAction,Protocol:Protocol,CIDR:CidrBlock}"
```

### Compare with the default NACL

```bash
# The default NACL allows all inbound and outbound — compare with private-nacl
DEFAULT_NACL_ID=$(awslocal ec2 describe-network-acls \
  --filters "Name=vpc-id,Values=$MAIN_VPC_ID" "Name=default,Values=true" \
  --query "NetworkAcls[0].NetworkAclId" --output text)

awslocal ec2 describe-network-acls \
  --network-acl-ids "$DEFAULT_NACL_ID" \
  --query "NetworkAcls[0].Entries"
```

### Understand NACL evaluation order

NACLs are stateless — both inbound and outbound rules must permit the traffic. Rules are evaluated in ascending rule number order; the first matching rule wins. In `private-nacl`:

- Rule 50 (deny SSH port 22) is evaluated **before** rule 100, so SSH is blocked even though port 22 falls inside the 1024-65535 range... wait — 22 does not fall inside 1024-65535. The explicit deny at rule 50 blocks SSH attempts directly on port 22, regardless of later rules.
- `Egress=false` means the rule applies to **inbound** traffic.
- `Egress=true` means the rule applies to **outbound** traffic.

---

## Part 7: VPC Peering

### List all peering connections

```bash
awslocal ec2 describe-vpc-peering-connections

# Name, ID, requester VPC, accepter VPC, status
awslocal ec2 describe-vpc-peering-connections \
  --query "VpcPeeringConnections[].{Name:Tags[?Key=='Name']|[0].Value,ID:VpcPeeringConnectionId,Requester:RequesterVpcInfo.VpcId,Accepter:AccepterVpcInfo.VpcId,Status:Status.Code}"
```

### Filter by status

```bash
# Only active peering connections
awslocal ec2 describe-vpc-peering-connections \
  --filters "Name=status-code,Values=active" \
  --query "VpcPeeringConnections[].{Name:Tags[?Key=='Name']|[0].Value,ID:VpcPeeringConnectionId,RequesterCIDR:RequesterVpcInfo.CidrBlock,AccepterCIDR:AccepterVpcInfo.CidrBlock}"
```

### Store peering connection ID and verify routes reference it

```bash
PCX_ID=$(awslocal ec2 describe-vpc-peering-connections \
  --filters "Name=tag:Name,Values=fintrust-main-to-partner" \
  --query "VpcPeeringConnections[0].VpcPeeringConnectionId" --output text)
echo "Peering Connection: $PCX_ID"

# Verify public-rt has a route via this peering connection
awslocal ec2 describe-route-tables \
  --filters "Name=tag:Name,Values=public-rt" \
  --query "RouteTables[0].Routes[?VpcPeeringConnectionId=='$PCX_ID']"

# Verify partner-rt also has a route via this peering connection
awslocal ec2 describe-route-tables \
  --filters "Name=tag:Name,Values=partner-rt" \
  --query "RouteTables[0].Routes[?VpcPeeringConnectionId=='$PCX_ID']"
```

---

## Part 8: VPC Endpoints

### List all endpoints

```bash
awslocal ec2 describe-vpc-endpoints

# Name, ID, type, service, state
awslocal ec2 describe-vpc-endpoints \
  --query "VpcEndpoints[].{Name:Tags[?Key=='Name']|[0].Value,ID:VpcEndpointId,Type:VpcEndpointType,Service:ServiceName,State:State}"
```

### Filter by VPC

```bash
awslocal ec2 describe-vpc-endpoints \
  --filters "Name=vpc-id,Values=$MAIN_VPC_ID"
```

### Show route table associations and endpoint policy

```bash
VPCE_ID=$(awslocal ec2 describe-vpc-endpoints \
  --filters "Name=tag:Name,Values=fintrust-s3-endpoint" \
  --query "VpcEndpoints[0].VpcEndpointId" --output text)

# Which route tables has the endpoint added its prefix list to?
awslocal ec2 describe-vpc-endpoints \
  --vpc-endpoint-ids "$VPCE_ID" \
  --query "VpcEndpoints[0].RouteTableIds"

# Show the endpoint policy (default policy allows all S3 access)
awslocal ec2 describe-vpc-endpoints \
  --vpc-endpoint-ids "$VPCE_ID" \
  --query "VpcEndpoints[0].PolicyDocument" \
  --output text | python3 -m json.tool
```

### Check prefix lists (S3 endpoint uses a managed prefix list)

```bash
# List all prefix lists — the S3 endpoint's prefix list will appear here
awslocal ec2 describe-prefix-lists

# Just managed prefix lists
awslocal ec2 describe-managed-prefix-lists

# Find the S3 prefix list for us-east-1
awslocal ec2 describe-prefix-lists \
  --query "PrefixLists[?contains(PrefixListName,'s3')].{Name:PrefixListName,ID:PrefixListId,CIDR:Cidrs}"
```

### Verify the prefix list route appears in private route tables

```bash
# The S3 endpoint automatically injects a prefix list route into private-app-rt and private-db-rt
awslocal ec2 describe-route-tables \
  --filters "Name=tag:Name,Values=private-app-rt" \
  --query "RouteTables[0].Routes[?DestinationPrefixListId]"

awslocal ec2 describe-route-tables \
  --filters "Name=tag:Name,Values=private-db-rt" \
  --query "RouteTables[0].Routes[?DestinationPrefixListId]"
```

---

## Part 9: Create Your Own Resources

### Create a new VPC

```bash
# Create a VPC with a /24 CIDR
NEW_VPC_ID=$(awslocal ec2 create-vpc \
  --cidr-block 192.168.0.0/24 \
  --query "Vpc.VpcId" --output text)
echo "New VPC: $NEW_VPC_ID"

# Enable DNS hostnames on the new VPC
awslocal ec2 modify-vpc-attribute \
  --vpc-id "$NEW_VPC_ID" \
  --enable-dns-hostnames '{"Value": true}'

# Enable DNS resolution support
awslocal ec2 modify-vpc-attribute \
  --vpc-id "$NEW_VPC_ID" \
  --enable-dns-support '{"Value": true}'

# Tag it
awslocal ec2 create-tags \
  --resources "$NEW_VPC_ID" \
  --tags Key=Name,Value=my-test-vpc Key=Environment,Value=lab
```

### Create a subnet

```bash
NEW_SUBNET_ID=$(awslocal ec2 create-subnet \
  --vpc-id "$NEW_VPC_ID" \
  --cidr-block 192.168.0.0/28 \
  --availability-zone us-east-1a \
  --query "Subnet.SubnetId" --output text)
echo "New Subnet: $NEW_SUBNET_ID"

# Tag it
awslocal ec2 create-tags \
  --resources "$NEW_SUBNET_ID" \
  --tags Key=Name,Value=my-test-subnet Key=Tier,Value=public

# Enable auto-assign public IP on the subnet
awslocal ec2 modify-subnet-attribute \
  --subnet-id "$NEW_SUBNET_ID" \
  --map-public-ip-on-launch
```

### Create a security group

```bash
NEW_SG_ID=$(awslocal ec2 create-security-group \
  --group-name my-test-sg \
  --description "My test security group" \
  --vpc-id "$NEW_VPC_ID" \
  --query "GroupId" --output text)
echo "New SG: $NEW_SG_ID"

# Authorize inbound HTTPS
awslocal ec2 authorize-security-group-ingress \
  --group-id "$NEW_SG_ID" \
  --protocol tcp \
  --port 443 \
  --cidr 0.0.0.0/0

# Authorize inbound HTTP
awslocal ec2 authorize-security-group-ingress \
  --group-id "$NEW_SG_ID" \
  --protocol tcp \
  --port 80 \
  --cidr 0.0.0.0/0

# Verify the rules were added
awslocal ec2 describe-security-groups --group-ids "$NEW_SG_ID" \
  --query "SecurityGroups[0].IpPermissions"
```

### Create an internet gateway and attach it

```bash
NEW_IGW_ID=$(awslocal ec2 create-internet-gateway \
  --query "InternetGateway.InternetGatewayId" --output text)
echo "New IGW: $NEW_IGW_ID"

# Tag it
awslocal ec2 create-tags \
  --resources "$NEW_IGW_ID" \
  --tags Key=Name,Value=my-test-igw

# Attach to the new VPC
awslocal ec2 attach-internet-gateway \
  --internet-gateway-id "$NEW_IGW_ID" \
  --vpc-id "$NEW_VPC_ID"
```

### Create a route table, add a route, and associate with a subnet

```bash
NEW_RT_ID=$(awslocal ec2 create-route-table \
  --vpc-id "$NEW_VPC_ID" \
  --query "RouteTable.RouteTableId" --output text)
echo "New Route Table: $NEW_RT_ID"

# Tag it
awslocal ec2 create-tags \
  --resources "$NEW_RT_ID" \
  --tags Key=Name,Value=my-test-rt

# Add a default internet route via the IGW
awslocal ec2 create-route \
  --route-table-id "$NEW_RT_ID" \
  --destination-cidr-block 0.0.0.0/0 \
  --gateway-id "$NEW_IGW_ID"

# Associate with the subnet
ASSOC_ID=$(awslocal ec2 associate-route-table \
  --route-table-id "$NEW_RT_ID" \
  --subnet-id "$NEW_SUBNET_ID" \
  --query "AssociationId" --output text)
echo "Association ID: $ASSOC_ID"
```

### Add tags to any resource

```bash
# Tag multiple resources at once
awslocal ec2 create-tags \
  --resources "$NEW_VPC_ID" "$NEW_SUBNET_ID" "$NEW_RT_ID" \
  --tags Key=CostCenter,Value=Platform Key=Project,Value=NetworkLab
```

---

## Part 10: Modify Existing Resources

### Add and remove a security group rule

```bash
# Get web-sg ID
WEB_SG_ID=$(awslocal ec2 describe-security-groups \
  --filters "Name=group-name,Values=web-sg" \
  --query "SecurityGroups[0].GroupId" --output text)

# Add a rule for port 8443
awslocal ec2 authorize-security-group-ingress \
  --group-id "$WEB_SG_ID" \
  --protocol tcp \
  --port 8443 \
  --cidr 0.0.0.0/0

# Verify the rule was added
awslocal ec2 describe-security-groups \
  --group-ids "$WEB_SG_ID" \
  --query "SecurityGroups[0].IpPermissions[?FromPort==\`8443\`]"

# Remove the rule
awslocal ec2 revoke-security-group-ingress \
  --group-id "$WEB_SG_ID" \
  --protocol tcp \
  --port 8443 \
  --cidr 0.0.0.0/0

# Verify the rule was removed
awslocal ec2 describe-security-groups \
  --group-ids "$WEB_SG_ID" \
  --query "SecurityGroups[0].IpPermissions[?FromPort==\`8443\`]"
```

### Update a tag and delete a tag

```bash
# Add a CostCenter tag to the main VPC
awslocal ec2 create-tags \
  --resources "$MAIN_VPC_ID" \
  --tags Key=CostCenter,Value=Platform

# Verify the tag
awslocal ec2 describe-vpcs \
  --vpc-ids "$MAIN_VPC_ID" \
  --query "Vpcs[0].Tags"

# Delete the CostCenter tag
awslocal ec2 delete-tags \
  --resources "$MAIN_VPC_ID" \
  --tags Key=CostCenter

# Verify it was removed
awslocal ec2 describe-vpcs \
  --vpc-ids "$MAIN_VPC_ID" \
  --query "Vpcs[0].Tags"
```

### Disassociate a subnet from a route table, then re-associate

```bash
# Find the association ID for private-app-subnet with private-app-rt
PRIVATE_APP_RT_ID=$(awslocal ec2 describe-route-tables \
  --filters "Name=tag:Name,Values=private-app-rt" \
  --query "RouteTables[0].RouteTableId" --output text)

ASSOC_ID=$(awslocal ec2 describe-route-tables \
  --route-table-ids "$PRIVATE_APP_RT_ID" \
  --query "RouteTables[0].Associations[?SubnetId=='$PRIVATE_APP_ID'].RouteTableAssociationId" \
  --output text)
echo "Association ID: $ASSOC_ID"

# Disassociate the subnet
awslocal ec2 disassociate-route-table --association-id "$ASSOC_ID"

# Re-associate with the same route table
awslocal ec2 associate-route-table \
  --route-table-id "$PRIVATE_APP_RT_ID" \
  --subnet-id "$PRIVATE_APP_ID"
```

### Modify VPC DNS settings

```bash
# Disable DNS hostnames on the main VPC (then re-enable)
awslocal ec2 modify-vpc-attribute \
  --vpc-id "$MAIN_VPC_ID" \
  --enable-dns-hostnames '{"Value": false}'

awslocal ec2 describe-vpc-attribute \
  --vpc-id "$MAIN_VPC_ID" \
  --attribute enableDnsHostnames

# Re-enable DNS hostnames
awslocal ec2 modify-vpc-attribute \
  --vpc-id "$MAIN_VPC_ID" \
  --enable-dns-hostnames '{"Value": true}'
```

---

## Part 11: Security Audit Commands

Use these commands to find misconfigurations in the pre-built environment. The `dev-sg` intentionally has dangerous rules; `fintrust-partner-vpc` has DNS hostnames disabled.

### Find security groups allowing unrestricted SSH (port 22 from 0.0.0.0/0)

```bash
# Should return NO results — web-sg restricts SSH to 10.0.0.0/8, not 0.0.0.0/0
awslocal ec2 describe-security-groups \
  --filters \
    "Name=ip-permission.from-port,Values=22" \
    "Name=ip-permission.to-port,Values=22" \
    "Name=ip-permission.cidr,Values=0.0.0.0/0" \
  --query "SecurityGroups[].{Name:GroupName,ID:GroupId,VPC:VpcId}"
```

### Find security groups with any 0.0.0.0/0 inbound rule

```bash
# dev-sg and web-sg should appear (web-sg allows 80/443 from anywhere)
awslocal ec2 describe-security-groups \
  --filters "Name=ip-permission.cidr,Values=0.0.0.0/0" \
  --query "SecurityGroups[].{Name:GroupName,ID:GroupId,VPC:VpcId}"
```

### Find all inbound rules for a specific CIDR

```bash
# Which SGs allow traffic from the documentation range 203.0.113.0/24?
awslocal ec2 describe-security-groups \
  --filters "Name=ip-permission.cidr,Values=203.0.113.0/24" \
  --query "SecurityGroups[].{Name:GroupName,ID:GroupId}"
```

### Find subnets with auto-assign public IP enabled

```bash
# Identifies which subnets will automatically attach a public IP to instances
awslocal ec2 describe-subnets \
  --filters "Name=map-public-ip-on-launch,Values=true" \
  --query "Subnets[].{Name:Tags[?Key=='Name']|[0].Value,CIDR:CidrBlock,AZ:AvailabilityZone,VPC:VpcId}"
```

### Find VPCs without an internet gateway (fully private VPCs)

```bash
# Get all VPC IDs
ALL_VPC_IDS=$(awslocal ec2 describe-vpcs \
  --query "Vpcs[].VpcId" --output text)

# Get all VPC IDs that have an IGW attached
VPC_WITH_IGW=$(awslocal ec2 describe-internet-gateways \
  --query "InternetGateways[].Attachments[].VpcId" --output text)

echo "All VPCs:      $ALL_VPC_IDS"
echo "VPCs with IGW: $VPC_WITH_IGW"
# VPCs in ALL_VPC_IDS but not in VPC_WITH_IGW are fully private
```

### Find route tables with a default internet route

```bash
# Route tables that route 0.0.0.0/0 through an IGW — these make subnets "public"
awslocal ec2 describe-route-tables \
  --query "RouteTables[?Routes[?DestinationCidrBlock=='0.0.0.0/0' && GatewayId && starts_with(GatewayId,'igw-')]].{Name:Tags[?Key=='Name']|[0].Value,ID:RouteTableId,VPC:VpcId}"
```

### Check which VPCs have DNS hostnames disabled

```bash
# Iterate over all VPCs and check the enableDnsHostnames attribute
# Partner VPC should show Value=false
for vpc_id in $(awslocal ec2 describe-vpcs \
  --query "Vpcs[].VpcId" --output text); do
  dns_hostnames=$(awslocal ec2 describe-vpc-attribute \
    --vpc-id "$vpc_id" \
    --attribute enableDnsHostnames \
    --query "EnableDnsHostnames.Value" --output text)
  vpc_name=$(awslocal ec2 describe-vpcs \
    --vpc-ids "$vpc_id" \
    --query "Vpcs[0].Tags[?Key=='Name']|[0].Value" --output text)
  echo "VPC $vpc_id ($vpc_name): DNS hostnames = $dns_hostnames"
done
```

### Find security groups with no associated resources (orphaned SGs)

```bash
# List all non-default security groups — in a real account, cross-reference with
# network interfaces to find which ones are truly unattached
awslocal ec2 describe-security-groups \
  --filters "Name=vpc-id,Values=$MAIN_VPC_ID" \
  --query "SecurityGroups[?GroupName!='default'].{Name:GroupName,ID:GroupId}" \
  --output table
```

### Find NACLs with "deny all" outbound rules

```bash
# NACLs that have an outbound deny rule (Egress=true, RuleAction=deny)
# private-nacl has one at rule 200
awslocal ec2 describe-network-acls \
  --query "NetworkAcls[].{Name:Tags[?Key=='Name']|[0].Value,DenyOutbound:Entries[?Egress==\`true\` && RuleAction=='deny']}"
```

### Check dev-sg for the runtime-added RDP rule

```bash
# The seed script adds port 3389 (RDP) from 0.0.0.0/0 at runtime
# This rule is NOT in Terraform — simulates out-of-band misconfiguration
DEV_SG_ID=$(awslocal ec2 describe-security-groups \
  --filters "Name=group-name,Values=dev-sg" \
  --query "SecurityGroups[0].GroupId" --output text)

awslocal ec2 describe-security-groups \
  --group-ids "$DEV_SG_ID" \
  --query "SecurityGroups[0].IpPermissions[].{Protocol:IpProtocol,FromPort:FromPort,ToPort:ToPort,CIDR:IpRanges[0].CidrIp}"
```

### Find all security group rules with port ranges that include dangerous ports

```bash
# Find SGs with rules covering port 3389 (RDP)
awslocal ec2 describe-security-groups \
  --filters \
    "Name=ip-permission.from-port,Values=3389" \
    "Name=ip-permission.to-port,Values=3389" \
  --query "SecurityGroups[].{Name:GroupName,ID:GroupId}"

# Find SGs with rules covering port 5432 (PostgreSQL) — should only be db-sg
awslocal ec2 describe-security-groups \
  --filters \
    "Name=ip-permission.from-port,Values=5432" \
    "Name=ip-permission.to-port,Values=5432" \
  --query "SecurityGroups[].{Name:GroupName,ID:GroupId,VPC:VpcId}"
```

---

## Quick Reference

```bash
# ── VPCs ───────────────────────────────────────────────────────────────────────
awslocal ec2 describe-vpcs
awslocal ec2 describe-vpcs --filters "Name=tag:Name,Values=<name>"
awslocal ec2 describe-vpcs --filters "Name=isDefault,Values=true"
awslocal ec2 describe-vpc-attribute --vpc-id $vpc --attribute enableDnsHostnames
awslocal ec2 describe-vpc-attribute --vpc-id $vpc --attribute enableDnsSupport
awslocal ec2 modify-vpc-attribute   --vpc-id $vpc --enable-dns-hostnames '{"Value": true}'
awslocal ec2 create-vpc             --cidr-block 10.1.0.0/16
awslocal ec2 describe-availability-zones

# ── Subnets ────────────────────────────────────────────────────────────────────
awslocal ec2 describe-subnets
awslocal ec2 describe-subnets --filters "Name=vpc-id,Values=$vpc"
awslocal ec2 describe-subnets --filters "Name=tag:Tier,Values=public"
awslocal ec2 describe-subnets --filters "Name=map-public-ip-on-launch,Values=true"
awslocal ec2 create-subnet          --vpc-id $vpc --cidr-block 10.1.1.0/24 --availability-zone us-east-1a
awslocal ec2 modify-subnet-attribute --subnet-id $subnet --map-public-ip-on-launch

# ── Internet Gateways ──────────────────────────────────────────────────────────
awslocal ec2 describe-internet-gateways
awslocal ec2 describe-internet-gateways --filters "Name=attachment.vpc-id,Values=$vpc"
awslocal ec2 create-internet-gateway
awslocal ec2 attach-internet-gateway    --internet-gateway-id $igw --vpc-id $vpc
awslocal ec2 detach-internet-gateway    --internet-gateway-id $igw --vpc-id $vpc

# ── Route Tables ───────────────────────────────────────────────────────────────
awslocal ec2 describe-route-tables
awslocal ec2 describe-route-tables --filters "Name=vpc-id,Values=$vpc"
awslocal ec2 describe-route-tables --filters "Name=association.subnet-id,Values=$subnet"
awslocal ec2 describe-route-tables --route-table-ids $rt_id
awslocal ec2 create-route-table     --vpc-id $vpc
awslocal ec2 create-route           --route-table-id $rt --destination-cidr-block 0.0.0.0/0 --gateway-id $igw
awslocal ec2 delete-route           --route-table-id $rt --destination-cidr-block 0.0.0.0/0
awslocal ec2 associate-route-table  --route-table-id $rt --subnet-id $subnet
awslocal ec2 disassociate-route-table --association-id $assoc_id

# ── Security Groups ────────────────────────────────────────────────────────────
awslocal ec2 describe-security-groups
awslocal ec2 describe-security-groups --filters "Name=vpc-id,Values=$vpc"
awslocal ec2 describe-security-groups --filters "Name=group-name,Values=web-sg"
awslocal ec2 describe-security-groups --group-ids $sg_id
awslocal ec2 describe-security-group-rules --filters "Name=group-id,Values=$sg_id"
awslocal ec2 create-security-group        --group-name $name --description "..." --vpc-id $vpc
awslocal ec2 authorize-security-group-ingress  --group-id $sg --protocol tcp --port 443 --cidr 0.0.0.0/0
awslocal ec2 revoke-security-group-ingress     --group-id $sg --protocol tcp --port 443 --cidr 0.0.0.0/0
awslocal ec2 authorize-security-group-egress   --group-id $sg --protocol tcp --port 443 --cidr 0.0.0.0/0
awslocal ec2 revoke-security-group-egress      --group-id $sg --protocol tcp --port 443 --cidr 0.0.0.0/0

# ── Network ACLs ───────────────────────────────────────────────────────────────
awslocal ec2 describe-network-acls
awslocal ec2 describe-network-acls --filters "Name=vpc-id,Values=$vpc"
awslocal ec2 describe-network-acls --filters "Name=association.subnet-id,Values=$subnet"
awslocal ec2 describe-network-acls --filters "Name=default,Values=true"
awslocal ec2 describe-network-acls --network-acl-ids $nacl_id

# ── VPC Peering ────────────────────────────────────────────────────────────────
awslocal ec2 describe-vpc-peering-connections
awslocal ec2 describe-vpc-peering-connections --filters "Name=status-code,Values=active"
awslocal ec2 create-vpc-peering-connection    --vpc-id $vpc --peer-vpc-id $peer_vpc
awslocal ec2 accept-vpc-peering-connection    --vpc-peering-connection-id $pcx_id

# ── VPC Endpoints ──────────────────────────────────────────────────────────────
awslocal ec2 describe-vpc-endpoints
awslocal ec2 describe-vpc-endpoints --filters "Name=vpc-id,Values=$vpc"
awslocal ec2 describe-prefix-lists
awslocal ec2 describe-managed-prefix-lists
awslocal ec2 create-vpc-endpoint  --vpc-id $vpc --service-name com.amazonaws.us-east-1.s3 \
                                   --vpc-endpoint-type Gateway --route-table-ids $rt1 $rt2

# ── Tags ───────────────────────────────────────────────────────────────────────
awslocal ec2 create-tags --resources $resource_id --tags Key=Name,Value=my-resource
awslocal ec2 delete-tags --resources $resource_id --tags Key=Name
awslocal ec2 describe-tags --filters "Name=resource-id,Values=$resource_id"
```
