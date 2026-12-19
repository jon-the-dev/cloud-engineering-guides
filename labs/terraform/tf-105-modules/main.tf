provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "tf-105"
      ManagedBy   = "terraform"
    }
  }
}

module "site" {
  source = "./modules/static-site"

  name_prefix   = "${var.project}-${var.environment}"
  website_dir   = "${path.module}/website"
  price_class   = var.price_class
  force_destroy = true
}
