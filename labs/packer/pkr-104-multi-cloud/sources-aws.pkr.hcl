source "amazon-ebs" "web" {
  region        = var.aws_region
  instance_type = "t3.micro"
  ami_name      = "pkr-104-nginx-${local.timestamp}"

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

  # Connect through SSM Session Manager, as in PKR-101. No inbound port.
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

  associate_public_ip_address = true

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }
  imds_support = "v2.0"

  tags          = merge(local.tags, { BaseAMI = "{{ .SourceAMI }}" })
  snapshot_tags = local.tags
  run_tags      = merge(local.tags, { Name = "pkr-104-packer-build" })
}
