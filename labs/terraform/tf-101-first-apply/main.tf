terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = "cloud-engineering-labs"
      Environment = "dev"
      Lab         = "tf-101"
    }
  }
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "first" {
  bucket = "labs-tf101-${data.aws_caller_identity.current.account_id}-${var.region}"
}

resource "aws_s3_bucket_public_access_block" "first" {
  bucket = aws_s3_bucket.first.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
