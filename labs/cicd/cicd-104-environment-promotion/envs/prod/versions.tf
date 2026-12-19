terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  backend "s3" {
    key          = "cicd-lab/prod/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
  }
}
