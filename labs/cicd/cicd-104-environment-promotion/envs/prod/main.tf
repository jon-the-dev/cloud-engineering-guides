locals {
  environment = "prod"
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = "cicd-lab"
      Environment = local.environment
      ManagedBy   = "terraform"
    }
  }
}

module "site" {
  source = "../../modules/site"

  environment = local.environment
  content_dir = "${path.root}/../../website"
  git_sha     = var.git_sha
}
