terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  # bucket and region come from backend.hcl at init time, because a backend
  # block can't reference variables. See backend.hcl.example.
  backend "s3" {
    key          = "tf-104/static-site/terraform.tfstate"
    encrypt      = true
    use_lockfile = true
  }
}
