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

variable "copy_regions" {
  type    = list(string)
  default = ["us-west-2"]
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "share_account_ids" {
  type    = list(string)
  default = []
}

locals {
  timestamp = formatdate("YYYYMMDD-hhmmss", timestamp())

  # 720 hours is 30 days.
  deprecate_at = timeadd(timestamp(), "720h")
}

source "amazon-ebs" "web" {
  region        = var.region
  instance_type = var.instance_type
  ami_name      = "pkr-201-nginx-${local.timestamp}"

  # Encrypt the snapshot with the account's default aws/ebs key.
  encrypt_boot = true

  # Copy the finished AMI to these regions. Each copy gets its own AMI ID.
  ami_regions = var.copy_regions

  # Accounts allowed to launch the AMI. Empty means private.
  ami_users = var.share_account_ids

  # Flag the AMI as deprecated 30 days after the build.
  deprecate_at = local.deprecate_at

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
    Name        = "pkr-201-nginx"
    Project     = "cloud-engineering-labs"
    Environment = "dev"
    Lab         = "pkr-201"
    BaseAMI     = "{{ .SourceAMI }}"
  }
  snapshot_tags = {
    Name        = "pkr-201-nginx"
    Project     = "cloud-engineering-labs"
    Environment = "dev"
    Lab         = "pkr-201"
  }
  run_tags = {
    Name        = "pkr-201-packer-build"
    Project     = "cloud-engineering-labs"
    Environment = "dev"
    Lab         = "pkr-201"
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

  # Record the AMI ID for every region in a file the publish script reads.
  post-processor "manifest" {
    output     = "manifest.json"
    strip_path = true
  }
}
