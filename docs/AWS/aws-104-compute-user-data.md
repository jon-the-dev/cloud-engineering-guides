# AWS-104: Compute with user data

You run a web server on Amazon Linux 2023 from a launch template and an Auto Scaling group, configure it at boot with user data, and get a shell through SSM Session Manager with no SSH key and no port 22. Then you change the user data the way you would in production: a new launch template version rolled out by an instance refresh.

## Objectives

- Write a launch template that pulls the current AL2023 AMI from a public SSM parameter
- Configure an instance at first boot with a user data script rendered by `templatefile`
- Get a shell through Session Manager with an instance profile and a security group that has no inbound rules
- Read cloud-init's logs to confirm what user data did, or why it failed
- Roll out a user data change with a new launch template version and an instance refresh

## Prerequisites

- [AWS-103: VPC networking](./aws-103-vpc.md), applied and still running. This lab finds that VPC by its `Name` tag.
- The [Session Manager plugin for the AWS CLI](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html). Check with `session-manager-plugin --version`.
- `TF_STATE_BUCKET` set as described in [Before you start](../AWS.md#before-you-start)
- Code: [`labs/aws/aws-104-compute-user-data`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/aws/aws-104-compute-user-data)

## Cost

About $0.02 an hour while it runs, in us-east-1:

| Item | Rate |
| --- | --- |
| One `t4g.micro` instance | about $0.0084 an hour |
| Its public IPv4 address | $0.005 an hour |
| 8 GB gp3 root volume | about $0.001 an hour |

All three bill by the hour (the volume by the GB-month). During an instance refresh you briefly run two instances. Left running for a month, this is around $14. Session Manager itself is free.

## Steps

### 1. Why no SSH

The old way was a key pair, port 22 open to the internet (or to an office IP that changes), and a private key file passed around the team. Every part of that is a liability: the key never expires, the open port gets scanned within minutes, and there's no record of who ran what.

Session Manager replaces all of it. The SSM agent, which is preinstalled on AL2023, makes an outbound HTTPS connection to Systems Manager. You open a shell with `aws ssm start-session`, authenticated by your IAM Identity Center session, and access is controlled by IAM policy like any other API call. The instance needs only two things: an instance profile with the `AmazonSSMManagedInstanceCore` managed policy, and outbound HTTPS. The security group needs no inbound rules at all.

### 2. Write the user data script

User data is a script cloud-init runs as root on the instance's first boot. Keep it short and fail loudly: `set -euo pipefail` makes the script stop at the first error so cloud-init reports a failure instead of half-configuring the box.

```bash
mkdir -p aws-104-compute-user-data/templates && cd aws-104-compute-user-data
```

Create `templates/user_data.sh.tftpl`:

```bash
#!/bin/bash
set -euo pipefail

dnf install -y nginx

cat > /usr/share/nginx/html/index.html <<'EOF'
<h1>${page_message}</h1>
EOF

systemctl enable --now nginx
echo "user data finished"
```

`${page_message}` is a `templatefile` variable that Terraform fills in before the script reaches the instance. The heredoc delimiter is quoted (`'EOF'`), so the shell copies the HTML as is. If you ever need a literal shell `${VAR}` in a template, write it as `$${VAR}` so Terraform leaves it alone.

### 3. Write the launch template and Auto Scaling group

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
    key          = "aws-labs/aws-104/terraform.tfstate"
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "aws-104"
    }
  }
}
```

Create `variables.tf`:

```hcl
variable "region" {
  description = "Region the aws-103 VPC lives in."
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

variable "vpc_name" {
  description = "Name tag of the VPC built in aws-103."
  type        = string
  default     = "aws-103-vpc"
}

variable "instance_type" {
  description = "Graviton (arm64) instance type. Must match the AMI architecture."
  type        = string
  default     = "t4g.micro"
}

variable "page_message" {
  description = "Text the user data script writes into the web page."
  type        = string
  default     = "Hello from launch template version 1"
}
```

Create `main.tf`:

```hcl
locals {
  name = "aws-104"
}

data "aws_vpc" "lab" {
  tags = {
    Name = var.vpc_name
  }
}

data "aws_subnets" "public" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.lab.id]
  }

  tags = {
    Tier = "public"
  }
}

data "aws_default_tags" "current" {}

data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

data "aws_iam_policy_document" "ec2_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "web" {
  name               = "${local.name}-web"
  assume_role_policy = data.aws_iam_policy_document.ec2_trust.json
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.web.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "web" {
  name = "${local.name}-web"
  role = aws_iam_role.web.name
}

resource "aws_security_group" "web" {
  name        = "${local.name}-web"
  description = "No inbound rules. Shell access goes through SSM."
  vpc_id      = data.aws_vpc.lab.id
}

resource "aws_vpc_security_group_egress_rule" "https" {
  security_group_id = aws_security_group.web.id
  description       = "HTTPS out for SSM and package repositories"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

resource "aws_launch_template" "web" {
  name                   = "${local.name}-web"
  image_id               = data.aws_ssm_parameter.al2023_arm64.insecure_value
  instance_type          = var.instance_type
  update_default_version = true

  user_data = base64encode(templatefile("${path.module}/templates/user_data.sh.tftpl", {
    page_message = var.page_message
  }))

  iam_instance_profile {
    arn = aws_iam_instance_profile.web.arn
  }

  network_interfaces {
    associate_public_ip_address = true
    security_groups             = [aws_security_group.web.id]
  }

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }

  tag_specifications {
    resource_type = "instance"
    tags          = merge(data.aws_default_tags.current.tags, { Name = "${local.name}-web" })
  }

  tag_specifications {
    resource_type = "volume"
    tags          = merge(data.aws_default_tags.current.tags, { Name = "${local.name}-web" })
  }
}

resource "aws_autoscaling_group" "web" {
  name                = "${local.name}-web"
  min_size            = 1
  max_size            = 2
  desired_capacity    = 1
  vpc_zone_identifier = data.aws_subnets.public.ids
  health_check_type   = "EC2"

  launch_template {
    id      = aws_launch_template.web.id
    version = aws_launch_template.web.latest_version
  }

  instance_refresh {
    strategy = "Rolling"

    preferences {
      min_healthy_percentage = 100
      max_healthy_percentage = 200
    }
  }
}
```

Walk through it top to bottom:

1. `data "aws_vpc"` and `data "aws_subnets"` look up the network from AWS-103 by tag. That's how separate Terraform stacks share infrastructure without sharing state: the network stack owns the VPC, this stack only reads it.
2. The AMI ID comes from a public SSM parameter that AWS updates whenever it publishes a new AL2023 image. No hardcoded `ami-` IDs that differ per Region and go stale. The catch: when AWS publishes a new image, your next `apply` creates a new launch template version and rolls the group. Production teams usually pin an AMI they've tested, or build their own with Packer (the containers and ops labs cover Packer).
3. `t4g.micro` is a Graviton (arm64) type, so the AMI parameter is the `arm64` one. A `t3.micro` would need the `x86_64` parameter instead.
4. The instance profile carries `AmazonSSMManagedInstanceCore`, which is what lets the SSM agent register.
5. The security group has one egress rule, HTTPS out, and no ingress rules. That covers both the SSM agent and `dnf`, since AL2023's package repositories are served over HTTPS from S3.
6. The network interface asks for a public IPv4 address so the instance can reach Systems Manager through the internet gateway. With a NAT gateway, or interface endpoints for SSM, it could sit in a private subnet instead; both cost more than this, as AWS-103 explains.
7. `http_tokens = "required"` turns on IMDSv2 only, which blocks the common SSRF attack where an app is tricked into fetching the instance's credentials from the metadata service.
8. Provider `default_tags` don't reach instances an Auto Scaling group launches, because the group launches them, not Terraform. The `tag_specifications` blocks merge the default tags in (read through `data "aws_default_tags"`) so instances and volumes still carry `Project` and `Environment` for cost reports.
9. `update_default_version = true` makes each change a new version and the default. The group pins `latest_version`, so a new version changes the group, and the `instance_refresh` block makes that change roll instances. The preferences launch a replacement before terminating the old instance (`max_healthy_percentage = 200`), so the page never goes down.

Create `outputs.tf`:

```hcl
output "asg_name" {
  description = "Name of the Auto Scaling group."
  value       = aws_autoscaling_group.web.name
}

output "launch_template_version" {
  description = "Launch template version the group launches from."
  value       = aws_launch_template.web.latest_version
}

output "ami_id" {
  description = "AL2023 arm64 AMI resolved from the public SSM parameter."
  value       = aws_launch_template.web.image_id
}
```

### 4. Apply

```bash
terraform init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="region=us-east-1"
terraform apply
```

The apply returns as soon as the group exists. The instance takes another minute or two to boot, run user data and register with Systems Manager. Watch for it:

```bash
aws ssm describe-instance-information \
  --query 'InstanceInformationList[].[InstanceId,PingStatus,PlatformName]' --output table
```

Wait until you see your instance with `Online` and `Amazon Linux`.

### 5. Open a shell and read cloud-init's logs

Find the instance ID and start a session:

```bash
INSTANCE_ID=$(aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names "$(terraform output -raw asg_name)" \
  --query 'AutoScalingGroups[0].Instances[0].InstanceId' --output text)

aws ssm start-session --target "${INSTANCE_ID}"
```

You're now `ssm-user` in a shell on the instance, with no key and no open port. Run these inside the session:

```bash
sudo cloud-init status --long
sudo tail -n 20 /var/log/cloud-init-output.log
sudo cat /var/lib/cloud/instance/user-data.txt
curl -s localhost
```

`cloud-init status --long` should report `status: done` with no errors. `cloud-init-output.log` holds everything your script printed, ending with `user data finished`. `user-data.txt` is the rendered script, with your message substituted in. `curl` returns `<h1>Hello from launch template version 1</h1>`.

When user data breaks, this is where you look. A typo in a package name shows up as a `dnf` error in `cloud-init-output.log`, and `cloud-init status` says `error`. Type `exit` to leave the session. The session itself is recorded in CloudTrail as a `StartSession` event, which you can't say about SSH.

### 6. Change the user data and roll it out

Editing user data on a running instance does nothing useful: cloud-init runs it once, on first boot. The way to change it is to replace the instances. Change the message:

```bash
terraform apply -var 'page_message=Hello from launch template version 2'
```

The plan shows `aws_launch_template.web` updated in place (a new version) and `aws_autoscaling_group.web` updated to that version. Because of the `instance_refresh` block, the update starts a refresh. Watch it:

```bash
aws autoscaling describe-instance-refreshes \
  --auto-scaling-group-name "$(terraform output -raw asg_name)" \
  --query 'InstanceRefreshes[0].[Status,PercentageComplete,StatusReason]'
```

It goes from `Pending` to `InProgress` to `Successful` over a few minutes. The group launches a new instance from version 2, waits for it to pass health checks, then terminates the old one.

Outside Terraform you'd start the same rollout with `aws autoscaling start-instance-refresh`. Pass `-var 'page_message=...'` on every later apply, or put it in a `terraform.tfvars` file, or the next plan will roll back to version 1's text.

## Verify

Run the check on the new instance without opening a shell, using Run Command:

```bash
INSTANCE_ID=$(aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names "$(terraform output -raw asg_name)" \
  --query 'AutoScalingGroups[0].Instances[0].InstanceId' --output text)

COMMAND_ID=$(aws ssm send-command \
  --instance-ids "${INSTANCE_ID}" \
  --document-name AWS-RunShellScript \
  --parameters 'commands=["curl -s localhost","cloud-init status"]' \
  --query Command.CommandId --output text)

sleep 5
aws ssm get-command-invocation \
  --command-id "${COMMAND_ID}" --instance-id "${INSTANCE_ID}" \
  --query StandardOutputContent --output text
```

The output is `<h1>Hello from launch template version 2</h1>` followed by `status: done`. If the instance ID is still the old one, the refresh hasn't finished; wait and rerun.

## Cleanup

```bash
terraform destroy
```

The Auto Scaling group terminates its instance as part of the destroy. Confirm nothing is left running:

```bash
aws ec2 describe-instances \
  --filters Name=tag:Lab,Values=aws-104 Name=instance-state-name,Values=pending,running \
  --query 'Reservations[].Instances[].InstanceId'
```

Then destroy AWS-103's VPC if you're done with it.

## Going further

- Break the user data on purpose (install a package that doesn't exist), roll it out, and find the error in `cloud-init-output.log`. Notice that the instance still passes EC2 health checks, which is why real setups put a load balancer health check in front (ticket 1 on the [AWS 200 practice tickets](./AWS200.md) page).
- Move the instances to the private subnets with AWS-103's NAT gateway turned on, and confirm Session Manager still works with no public IP.
- Turn on Session Manager session logging to a CloudWatch log group so every command typed in a session is kept.
