# PKR-101: Bake an AMI with Packer

You build an Amazon Machine Image with nginx already installed, so an instance launched from it serves a page the moment it boots. Packer does the work: it starts a temporary instance, runs your install steps, snapshots the disk, registers the AMI and deletes the instance.

Read [Immutable infrastructure](./Immutable.md) first if you want the reasoning behind baking images instead of configuring servers after launch.

## Objectives

- Write a Packer template in HCL2 with a pinned plugin
- Find the current Amazon Linux 2023 AMI with a filter instead of hard-coding an ID
- Provision the build instance through SSM Session Manager, with no SSH port open
- Fail the build when a smoke test fails
- Deregister an AMI and delete its snapshot

## Prerequisites

- [Prerequisites](../getting-started/prerequisites.md): AWS CLI signed in with a role
- [Packer](https://developer.hashicorp.com/packer/install) 1.11 or newer (`packer version`)
- The [Session Manager plugin](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager-working-with-install-plugin.html) for the AWS CLI (`session-manager-plugin` prints a success message)
- A default VPC in us-east-1. Every account starts with one. If yours was deleted, add `subnet_id = "subnet-..."` to the `source` block, naming a public subnet.
- Code: [`labs/packer/pkr-101-nginx-ami`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/packer/pkr-101-nginx-ami)

Your role needs to manage EC2 instances and AMIs, create a temporary IAM role and instance profile, and start SSM sessions. An administrator role in a sandbox account covers it.

## Cost

Under $0.05 if you clean up the same day. The build runs a `t3.micro` for three to eight minutes. The result is an EBS snapshot, which bills at $0.05 per GB-month for the blocks it uses, so a forgotten AMI from this lab costs up to $0.40 a month. AMIs pile up quietly when every build leaves one behind, which is why this lab's cleanup is not optional.

## Steps

### 1. Write the template

Make a directory and create `web.pkr.hcl` in it:

```bash
mkdir golden-ami
cd golden-ami
```

```hcl
packer {
  required_version = ">= 1.11"

  required_plugins {
    amazon = {
      source  = "github.com/hashicorp/amazon"
      version = "~> 1.8"
    }
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

locals {
  timestamp = formatdate("YYYYMMDD-hhmmss", timestamp())
}

source "amazon-ebs" "web" {
  region        = var.region
  instance_type = var.instance_type
  ami_name      = "pkr-101-nginx-${local.timestamp}"

  source_ami_filter {
    filters = {
      name                = "al2023-ami-2023.*-x86_64"
      architecture        = "x86_64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    owners      = ["amazon"]
    most_recent = true
  }

  # Connect through SSM Session Manager. Packer opens no inbound port.
  ssh_username  = "ec2-user"
  ssh_interface = "session_manager"

  temporary_iam_instance_profile_policy_document {
    Version = "2012-10-17"
    Statement {
      Effect = "Allow"
      Action = [
        "ssm:UpdateInstanceInformation",
        "ssmmessages:CreateControlChannel",
        "ssmmessages:CreateDataChannel",
        "ssmmessages:OpenControlChannel",
        "ssmmessages:OpenDataChannel",
      ]
      Resource = ["*"]
    }
  }

  # The build instance needs a route out to reach SSM and the package repos.
  associate_public_ip_address = true

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }
  imds_support = "v2.0"

  tags = {
    Name        = "pkr-101-nginx"
    Project     = "cloud-engineering-labs"
    Environment = "dev"
    Lab         = "pkr-101"
    BaseAMI     = "{{ .SourceAMI }}"
  }
  snapshot_tags = {
    Name        = "pkr-101-nginx"
    Project     = "cloud-engineering-labs"
    Environment = "dev"
    Lab         = "pkr-101"
  }
  run_tags = {
    Name        = "pkr-101-packer-build"
    Project     = "cloud-engineering-labs"
    Environment = "dev"
    Lab         = "pkr-101"
  }
}

build {
  sources = ["source.amazon-ebs.web"]

  provisioner "shell" {
    inline = [
      "sudo dnf install -y nginx",
      "sudo systemctl enable nginx",
      "echo '<h1>Baked by Packer</h1>' | sudo tee /usr/share/nginx/html/index.html",
    ]
  }

  # Smoke test. If nginx doesn't serve the page, the build fails and no AMI is made.
  provisioner "shell" {
    inline = [
      "sudo systemctl start nginx",
      "curl --fail --silent http://localhost/ | grep 'Baked by Packer'",
    ]
  }
}
```

The template has four parts.

The `packer` block pins the Amazon plugin. Packer's builders live in plugins that are versioned separately from Packer itself, and `~> 1.8` accepts any 1.x release from 1.8 up.

`source_ami_filter` picks the base image. AMI IDs differ by region and a new Amazon Linux 2023 image comes out every few weeks, so a hard-coded ID is out of date almost immediately. The filter asks for the newest AL2023 x86 image owned by Amazon. The `owners` line matters: without it, anyone could publish an AMI with a matching name and you'd build on it.

The connection settings are where this differs from most Packer examples. By default Packer creates a key pair, opens port 22 to the internet on a temporary security group, and connects over SSH. `ssh_interface = "session_manager"` tunnels the connection through SSM instead, so the security group has no inbound rule at all. The SSM agent on the instance needs permission to register and open the tunnel, and `temporary_iam_instance_profile_policy_document` has Packer create a role with exactly those five actions for the length of the build.

The `build` block has two provisioners. The first installs nginx with `dnf`, the package manager on Amazon Linux 2023, enables it at boot and writes a page. The second is a smoke test: start nginx, fetch the page, check the content. A provisioner that exits non-zero fails the build, and Packer deletes the instance without creating an AMI. An image that can't serve its page never gets registered.

`imds_support = "v2.0"` and the `metadata_options` block require IMDSv2 on the build instance and on every instance later launched from the AMI.

### 2. Install the plugin

```bash
packer init .
```

This downloads the Amazon plugin named in `required_plugins`. You should see a line saying it installed a `github.com/hashicorp/amazon` plugin at version 1.8 or later. If the plugin is already installed, `init` prints nothing.

### 3. Format and validate

```bash
packer fmt .
packer validate .
```

`fmt` rewrites the file in the standard style and prints the name of any file it changed. `validate` checks the syntax and every setting without calling AWS, and should print `The configuration is valid.` Run both before every build and in any pipeline that builds images.

### 4. Build

```bash
packer build .
```

The build takes three to eight minutes. The output is a log of each stage, and it's worth reading once. In order, expect to see Packer find the source AMI and print its ID, create the temporary IAM instance profile and security group, launch the instance, wait for the SSM agent and open a session, run the two provisioners (the `dnf` output scrolls past, then the page's HTML prints twice, once from `tee` as the page is written and once from the smoke test), stop the instance, create the AMI, and delete everything temporary.

The log still says "Waiting for SSH" and "Connected to SSH", because SSH runs inside the Session Manager tunnel. Packer also still creates a temporary key pair for that SSH session and deletes it at the end, even though no port is open.

The last lines name the artifact:

```text
==> Builds finished. The artifacts of successful builds are:
--> amazon-ebs.web: AMIs were created:
us-east-1: ami-0123456789abcdef0
```

Your AMI ID will be different.

If the build stalls at "Waiting for SSH" and times out, the instance couldn't reach Systems Manager. Check that the Session Manager plugin is installed locally and that the default subnet's route table has a route to an internet gateway.

## Verify

Find the AMI by the tag the template put on it:

```bash
aws ec2 describe-images \
  --region us-east-1 \
  --owners self \
  --filters "Name=tag:Lab,Values=pkr-101" \
  --query 'Images[].{id:ImageId,name:Name,state:State,base:Tags[?Key==`BaseAMI`]|[0].Value,imds:ImdsSupport}' \
  --output table
```

You should see one image with state `available`, a name starting `pkr-101-nginx-`, the ID of the Amazon Linux image it was built from, and `v2.0` for IMDS support. With a single image the AWS CLI prints the table vertically, one line per field, instead of a row under column headers.

Confirm nothing from the build is still running:

```bash
aws ec2 describe-instances \
  --region us-east-1 \
  --filters "Name=tag:Lab,Values=pkr-101" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'Reservations[].Instances[].InstanceId'
```

The result should be an empty list.

## Cleanup

An AMI is two things: a registration and one or more EBS snapshots. Deregistering the AMI doesn't delete the snapshot, and the snapshot is the part that costs money. Remove both, for every AMI this lab built:

```bash
for ami in $(aws ec2 describe-images --region us-east-1 --owners self \
    --filters "Name=tag:Lab,Values=pkr-101" \
    --query 'Images[].ImageId' --output text); do
  snapshots=$(aws ec2 describe-images --region us-east-1 --image-ids "$ami" \
    --query 'Images[0].BlockDeviceMappings[].Ebs.SnapshotId' --output text)

  echo "Deregistering $ami"
  aws ec2 deregister-image --region us-east-1 --image-id "$ami"

  echo "$snapshots" | tr '\t' '\n' | while read -r snapshot; do
    [ -n "$snapshot" ] || continue
    echo "Deleting $snapshot"
    aws ec2 delete-snapshot --region us-east-1 --snapshot-id "$snapshot"
  done
done
```

Check both are gone:

```bash
aws ec2 describe-images --region us-east-1 --owners self \
  --filters "Name=tag:Lab,Values=pkr-101" --query 'Images[].ImageId'

aws ec2 describe-snapshots --region us-east-1 --owner-ids self \
  --filters "Name=tag:Lab,Values=pkr-101" --query 'Snapshots[].SnapshotId'
```

Both should print an empty list.

If a build was interrupted, Packer may not have removed its temporary resources. Look for an instance tagged `Lab=pkr-101` with the command from the Verify section and terminate it, then check IAM for a role whose name starts with `packer-`.

## Going further

- Launch an instance from the AMI with no user data, in a security group that allows port 80 from your address, and curl it. Then terminate it. AWS-1xx labs cover launch templates.
- Break the smoke test on purpose (grep for text the page doesn't contain), run the build, and confirm no AMI was registered.
- Replace `source_ami_filter` with the public SSM parameter AWS maintains for the latest AL2023 image, using the plugin's `amazon-parameterstore` data source and the parameter `/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64`.
- Add a `manifest` post-processor so the build writes the AMI ID to a JSON file a pipeline can read.
- Set `deprecate_at` so old images are marked deprecated automatically, and write down a retention rule: how many past AMIs do you keep, and what deletes the rest?
- Build an ARM image: change the filter to `arm64` and the instance type to `t4g.micro`.

## Next labs

- [PKR-102: Bake an Azure image with Packer](./pkr-102-azure-image.md)
- [PKR-103: Bake a Google Cloud image with Packer](./pkr-103-gcp-image.md)
- [PKR-104: One template, three clouds](./pkr-104-multi-cloud.md)
- [PKR-201: AMI lifecycle on AWS](./pkr-201-ami-lifecycle.md)
