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
