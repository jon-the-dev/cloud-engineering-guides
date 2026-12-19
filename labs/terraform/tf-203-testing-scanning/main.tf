provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}

module "site" {
  source = "./modules/static-site"

  name          = "${var.project}-${var.environment}"
  content_dir   = "${path.root}/website"
  force_destroy = var.environment != "prod"

  versioning_enabled = true
}
