# Used with: tflint --config tflint.aws.hcl --init, then tflint --config tflint.aws.hcl
plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}

rule "aws_resource_missing_tags" {
  enabled = true
  tags    = ["Project", "Environment", "Owner", "CostCenter", "ManagedBy"]
}
