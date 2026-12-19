# AWS-103: VPC networking

You build a VPC across two Availability Zones with public and private subnets, route tables, security groups that reference each other instead of IP ranges, and a free S3 gateway endpoint. A NAT gateway is in the code but switched off, because it's the most common surprise on a lab bill. AWS-104 launches servers into this VPC.

## Objectives

- Lay out a two-AZ VPC with public and private subnets using `cidrsubnet`
- Explain what makes a subnet "public" (its route table, nothing else)
- Write security groups that allow traffic by group membership, not by CIDR
- Add an S3 gateway endpoint and see it in the route tables
- Decide when a NAT gateway is worth its hourly cost, and turn it on with one variable

## Prerequisites

- [AWS-101: Account setup and guardrails](./aws-101-account-guardrails.md)
- Terraform fundamentals (tf-1xx), and `TF_STATE_BUCKET` set as described in [Before you start](../AWS.md#before-you-start)
- Code: [`labs/aws/aws-103-vpc`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/aws/aws-103-vpc)

## Cost

$0.00 with the defaults. VPCs, subnets, route tables, internet gateways, security groups and S3 gateway endpoints are free.

If you set `enable_nat_gateway = true`, the NAT gateway bills about $0.045 an hour (roughly $33 a month) plus $0.045 per GB it processes, and its Elastic IP bills $0.005 an hour as a public IPv4 address. Prices are for us-east-1. Turn it off again the same day.

## Steps

### 1. Plan the address space

The VPC gets `10.0.0.0/16` (65,536 addresses). Each subnet gets a `/24` (256 addresses, of which AWS reserves 5). `cidrsubnet(var.vpc_cidr, 8, n)` adds 8 bits to the /16 prefix and picks the nth /24:

| Subnet | `cidrsubnet` call | CIDR |
| --- | --- | --- |
| public, AZ a | `cidrsubnet("10.0.0.0/16", 8, 0)` | `10.0.0.0/24` |
| public, AZ b | `cidrsubnet("10.0.0.0/16", 8, 1)` | `10.0.1.0/24` |
| private, AZ a | `cidrsubnet("10.0.0.0/16", 8, 10)` | `10.0.10.0/24` |
| private, AZ b | `cidrsubnet("10.0.0.0/16", 8, 11)` | `10.0.11.0/24` |

Try it yourself in `terraform console` before you write any resources:

```bash
mkdir aws-103-vpc && cd aws-103-vpc
echo 'cidrsubnet("10.0.0.0/16", 8, 10)' | terraform console
```

Leaving a gap between public and private numbers means you can add more public subnets later without renumbering. Pick a VPC range that won't overlap with networks you might connect to one day (an office VPN, another VPC you peer with); changing it later means rebuilding the VPC.

### 2. Write the network

Create `versions.tf`:

```hcl
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  backend "s3" {
    key          = "aws-labs/aws-103/terraform.tfstate"
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "aws-103"
    }
  }
}
```

Create `variables.tf`:

```hcl
variable "region" {
  description = "Region to build the VPC in."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Value of the Project tag."
  type        = string
  default     = "aws-labs"
}

variable "environment" {
  description = "Value of the Environment tag."
  type        = string
  default     = "lab"
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC. Each subnet takes a /24 out of it."
  type        = string
  default     = "10.0.0.0/16"
}

variable "enable_nat_gateway" {
  description = "Create one NAT gateway so private subnets can reach the internet. Bills hourly."
  type        = bool
  default     = false
}
```

Create `main.tf`:

```hcl
data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  name = "aws-103"
  azs  = slice(data.aws_availability_zones.available.names, 0, 2)
}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = "${local.name}-vpc"
  }
}

resource "aws_default_security_group" "default" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${local.name}-default-unused"
  }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${local.name}-igw"
  }
}

resource "aws_subnet" "public" {
  count = length(local.azs)

  vpc_id            = aws_vpc.main.id
  availability_zone = local.azs[count.index]
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, count.index)

  tags = {
    Name = "${local.name}-public-${local.azs[count.index]}"
    Tier = "public"
  }
}

resource "aws_subnet" "private" {
  count = length(local.azs)

  vpc_id            = aws_vpc.main.id
  availability_zone = local.azs[count.index]
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, count.index + 10)

  tags = {
    Name = "${local.name}-private-${local.azs[count.index]}"
    Tier = "private"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "${local.name}-public"
  }
}

resource "aws_route_table_association" "public" {
  count = length(aws_subnet.public)

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = "${local.name}-private"
  }
}

resource "aws_route_table_association" "private" {
  count = length(aws_subnet.private)

  subnet_id      = aws_subnet.private[count.index].id
  route_table_id = aws_route_table.private.id
}

resource "aws_eip" "nat" {
  count = var.enable_nat_gateway ? 1 : 0

  domain = "vpc"

  tags = {
    Name = "${local.name}-nat"
  }
}

resource "aws_nat_gateway" "main" {
  count = var.enable_nat_gateway ? 1 : 0

  allocation_id = aws_eip.nat[0].id
  subnet_id     = aws_subnet.public[0].id

  tags = {
    Name = "${local.name}-nat"
  }

  depends_on = [aws_internet_gateway.main]
}

resource "aws_route" "private_nat" {
  count = var.enable_nat_gateway ? 1 : 0

  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.main[0].id
}

resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.main.id
  service_name      = "com.amazonaws.${var.region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = [aws_route_table.public.id, aws_route_table.private.id]

  tags = {
    Name = "${local.name}-s3"
  }
}
```

What makes the public subnets public is only that their route table sends `0.0.0.0/0` to the internet gateway. The private route table has no default route at all with the NAT off, so instances there can reach other addresses in the VPC and S3 (through the endpoint) and nothing else.

`map_public_ip_on_launch` is left at its default of false, even on public subnets. Every public IPv4 address bills $0.005 an hour, so whatever launches there should ask for one explicitly. AWS-104 does.

`aws_default_security_group` with no rules strips the allow-all rules from the VPC's default security group. Anything launched without an explicit group then gets no access, which is the safe failure.

### 3. NAT gateways and what they cost

Instances in private subnets often need outbound internet: OS updates, a third-party API, pulling a container image. A NAT gateway provides that without giving them public addresses. It's also hourly, per AZ, plus a charge on every gigabyte through it. Production designs put one NAT gateway in each AZ so losing an AZ doesn't cut off the others, which triples the bill for three AZs.

This lab makes one NAT optional with `count = var.enable_nat_gateway ? 1 : 0`. Before you turn it on, check whether you need it:

1. Traffic to S3 and DynamoDB can go through gateway endpoints, which are free. Amazon Linux 2023's package repositories are hosted in S3, so with the right endpoint policy a private instance can install packages without NAT.
2. Other AWS APIs (SSM, ECR, Secrets Manager) can go through interface endpoints. Those bill hourly per AZ as well, so they're only cheaper than NAT once you need few of them and send a lot of data.
3. For a lab, a public subnet with no inbound rules is the cheapest way to give an instance outbound access. AWS-104 does that.

To see the NAT path, apply with it on, look, then turn it off:

```bash
terraform apply -var enable_nat_gateway=true
terraform apply -var enable_nat_gateway=false
```

### 4. Write security groups that reference each other

Create `security_groups.tf`:

```hcl
resource "aws_security_group" "web" {
  name        = "${local.name}-web"
  description = "Public entry point, such as a load balancer"
  vpc_id      = aws_vpc.main.id

  tags = {
    Name = "${local.name}-web"
  }
}

resource "aws_security_group" "app" {
  name        = "${local.name}-app"
  description = "Application servers, reachable only from the web tier"
  vpc_id      = aws_vpc.main.id

  tags = {
    Name = "${local.name}-app"
  }
}

resource "aws_security_group" "db" {
  name        = "${local.name}-db"
  description = "Database, reachable only from the app tier"
  vpc_id      = aws_vpc.main.id

  tags = {
    Name = "${local.name}-db"
  }
}

resource "aws_vpc_security_group_ingress_rule" "web_https" {
  security_group_id = aws_security_group.web.id
  description       = "HTTPS from anywhere"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "web_to_app" {
  security_group_id            = aws_security_group.web.id
  description                  = "Forward to the app tier"
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_vpc_security_group_ingress_rule" "app_from_web" {
  security_group_id            = aws_security_group.app.id
  description                  = "App port from the web tier only"
  referenced_security_group_id = aws_security_group.web.id
  ip_protocol                  = "tcp"
  from_port                    = 8080
  to_port                      = 8080
}

resource "aws_vpc_security_group_egress_rule" "app_https" {
  security_group_id = aws_security_group.app.id
  description       = "HTTPS out for package installs and AWS APIs"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_vpc_security_group_egress_rule" "app_to_db" {
  security_group_id            = aws_security_group.app.id
  description                  = "PostgreSQL to the db tier"
  referenced_security_group_id = aws_security_group.db.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

resource "aws_vpc_security_group_ingress_rule" "db_from_app" {
  security_group_id            = aws_security_group.db.id
  description                  = "PostgreSQL from the app tier only"
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}
```

Three tiers, and each rule names a security group instead of an address range. "App accepts 8080 from members of the web group" stays correct when instances come and go, scale out, or get new IPs; a rule like "accept 8080 from `10.0.0.0/16`" lets in everything in the VPC. The database group accepts 5432 from the app group and nothing else, so nothing on the internet and nothing in the web tier can reach the database directly.

The rules use the standalone `aws_vpc_security_group_ingress_rule` and `aws_vpc_security_group_egress_rule` resources rather than inline `ingress` blocks. Each rule is its own resource with its own ID, so changing one rule doesn't replace the rest, and the three groups can reference each other without a dependency cycle.

Terraform removes the default allow-all egress rule from any security group it creates, so egress is explicit too. The app tier can send HTTPS anywhere (package repositories and AWS APIs) and PostgreSQL only to the db group.

### 5. Add outputs and apply

Create `outputs.tf`:

```hcl
output "vpc_id" {
  description = "ID of the VPC."
  value       = aws_vpc.main.id
}

output "public_subnet_ids" {
  description = "Public subnet IDs, one per AZ."
  value       = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  description = "Private subnet IDs, one per AZ."
  value       = aws_subnet.private[*].id
}

output "web_security_group_id" {
  description = "Security group for the public entry point."
  value       = aws_security_group.web.id
}

output "app_security_group_id" {
  description = "Security group for application servers."
  value       = aws_security_group.app.id
}

output "db_security_group_id" {
  description = "Security group for the database."
  value       = aws_security_group.db.id
}
```

```bash
terraform init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="region=us-east-1"
terraform plan
terraform apply
```

## Verify

Look at the routes in both route tables:

```bash
aws ec2 describe-route-tables \
  --filters "Name=vpc-id,Values=$(terraform output -raw vpc_id)" \
  --query 'RouteTables[].{table: Tags[?Key==`Name`]|[0].Value, routes: Routes[].[DestinationCidrBlock || DestinationPrefixListId, GatewayId || NatGatewayId]}'
```

`aws-103-public` has three routes: `10.0.0.0/16` to `local`, `0.0.0.0/0` to an `igw-` ID, and a `pl-` prefix list (S3's address ranges) to a `vpce-` ID. `aws-103-private` has the local route and the S3 endpoint route only. A third table, the VPC's main route table, has only the local route; no subnet uses it.

Check that the database group allows nothing but the app group:

```bash
aws ec2 describe-security-group-rules \
  --filters "Name=group-id,Values=$(terraform output -raw db_security_group_id)" \
  --query 'SecurityGroupRules[].[IsEgress,FromPort,CidrIpv4,ReferencedGroupInfo.GroupId]' \
  --output table
```

You see one ingress rule on 5432 whose referenced group is the app group's ID, and no CIDR.

## Cleanup

AWS-104 builds on this VPC. If you're going straight on, leave it; it costs nothing with the NAT off. Otherwise:

```bash
terraform destroy
```

If you turned the NAT gateway on, confirm it's gone:

```bash
aws ec2 describe-nat-gateways --filter Name=state,Values=available --query 'NatGateways[].NatGatewayId'
```

## Going further

- Turn on VPC flow logs to a CloudWatch log group with a short retention and look at the rejected traffic.
- Add a network ACL to the private subnets and explain why most teams rely on security groups instead.
- Add IPv6: an Amazon-provided `/56` for the VPC, a `/64` per subnet, and an egress-only internet gateway for the private subnets. Egress-only gateways are free, unlike NAT.
