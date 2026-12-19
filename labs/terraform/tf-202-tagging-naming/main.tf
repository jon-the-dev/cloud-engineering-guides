locals {
  name_prefix = "${var.org}-${var.project}-${var.environment}"

  tags = merge(var.required_tags, {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
  })

  required_tag_keys = ["Project", "Environment", "Owner", "CostCenter", "ManagedBy"]
}

provider "aws" {
  region = var.region

  default_tags {
    tags = local.tags
  }
}

module "site" {
  source = "./modules/static-site"

  name        = "${local.name_prefix}-site"
  content_dir = "${path.root}/website"
}

check "required_tags_present" {
  assert {
    condition = alltrue([
      for key in local.required_tag_keys : contains(keys(module.site.bucket_tags), key)
    ])
    error_message = "The site bucket is missing at least one of: ${join(", ", local.required_tag_keys)}."
  }
}

resource "aws_resourcegroups_group" "env" {
  name        = "${local.name_prefix}-resources"
  description = "Everything tagged Project=${var.project} and Environment=${var.environment}."

  resource_query {
    query = jsonencode({
      ResourceTypeFilters = ["AWS::AllSupported"]
      TagFilters = [
        { Key = "Project", Values = [var.project] },
        { Key = "Environment", Values = [var.environment] },
      ]
    })
  }
}
