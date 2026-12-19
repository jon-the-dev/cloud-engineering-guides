locals {
  environment = "test"
}

provider "aws" {
  region              = var.region
  allowed_account_ids = var.allowed_account_ids

  dynamic "assume_role" {
    for_each = var.deploy_role_arn == null ? [] : [var.deploy_role_arn]

    content {
      role_arn = assume_role.value
    }
  }

  default_tags {
    tags = {
      Project     = var.project
      Environment = local.environment
      ManagedBy   = "terraform"
    }
  }
}

module "site" {
  source = "../../modules/static-site"

  name                     = "${var.project}-${local.environment}"
  content_dir              = "${path.root}/../../website"
  price_class              = var.price_class
  force_destroy            = var.force_destroy
  versioning_enabled       = var.versioning_enabled
  security_headers_enabled = var.security_headers_enabled
}
