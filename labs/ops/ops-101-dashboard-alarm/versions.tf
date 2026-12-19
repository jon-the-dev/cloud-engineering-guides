terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}

# CloudFront is a global service. It publishes its metrics in us-east-1 only,
# so the alarm and dashboard live there whatever region your origin is in.
provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "ops-101"
    }
  }
}
