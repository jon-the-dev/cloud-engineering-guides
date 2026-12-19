terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  # bucket and region come from backend.hcl at init time.
  backend "s3" {
    key          = "tf-105/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
