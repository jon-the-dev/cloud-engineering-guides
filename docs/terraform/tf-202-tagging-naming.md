# TF-202: Tagging and naming

You'll apply one naming convention and a set of required tags to everything Terraform creates, then make the code refuse to plan when someone leaves a tag out. Tags are how a bill gets split by team and environment, and how you find everything that belongs to one project at 2am. Both only work if every resource carries them, which means enforcing them in code.

## Objectives

- Set tags once on the provider with `default_tags` and know where it stops working
- Build resource names from a convention in `locals`, not by typing them
- Reject a missing or blank required tag at plan time with variable validation
- Catch untagged resources with a tflint rule and a `check` block
- Turn tags into cost allocation data and a per-environment resource group

## Prerequisites

- [Prerequisites](../getting-started/prerequisites.md)
- Labs TF-101 through TF-105, and TF-201 for the idea of an environment
- tflint installed (`tflint --version`)
- Code: [`labs/terraform/tf-202-tagging-naming`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/terraform/tf-202-tagging-naming)

## Cost

The static site is the same private S3 bucket and CloudFront distribution as before, with no hourly charge. A resource group is free. Expect cents if you clean up the same day. Cost Explorer's API charges $0.01 per request, so use the console for the cost allocation step if you want it to be free.

## Steps

### 1. Pick the convention before writing code

Names and tag keys are cheap to choose and expensive to change. Renaming an S3 bucket or a CloudFront origin access control means destroying and recreating it. Renaming a tag key splits your cost reports in two. Decide once.

Names follow `<org>-<project>-<environment>-<purpose>`, all lowercase, hyphen separated: `acme-tf202-dev-site`. Lowercase and hyphens are the common denominator across AWS services (S3 buckets allow nothing else). Leave out the region and the resource type. The region is visible in the console, and the type is in the ARN. S3 bucket names are global, so the module appends your account ID to keep them unique, and that leaves you about 40 characters for the prefix. The validation below enforces that.

Tag keys are `PascalCase` and fixed. Tag keys are case sensitive, so `Environment` and `environment` are two different keys, and a cost report grouped by one ignores the other. These five are required on everything:

| Key | Example | Why it exists |
| --- | --- | --- |
| `Project` | `tf202` | Group everything that ships together |
| `Environment` | `dev` | Split dev spend from prod spend |
| `Owner` | `platform-team` | Who to ask, and who gets the bill |
| `CostCenter` | `1234` | The accounting code finance recognizes |
| `ManagedBy` | `terraform` | Tells a human not to edit it in the console |

### 2. Create the directory and copy the shared code

```bash
mkdir -p ~/tf-202 && cd ~/tf-202
cp -r /path/to/cloud-engineering-guides/labs/terraform/tf-202-tagging-naming/modules .
cp -r /path/to/cloud-engineering-guides/labs/terraform/tf-202-tagging-naming/website .
```

The `modules/static-site` module is the one TF-105 teaches you to write, with one addition for this lab: it exports `bucket_tags`, the bucket's full set of tags as AWS sees them. You'll use that in a check.

### 3. Declare the inputs and validate them

Validation runs before any API call, so a bad value fails in seconds without credentials.

```hcl
# versions.tf
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}
```

```hcl
# variables.tf
variable "org" {
  description = "Short organisation name, the first part of every resource name."
  type        = string
  default     = "acme"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,14}$", var.org))
    error_message = "org must be 2 to 15 lowercase letters or digits, starting with a letter."
  }
}

variable "project" {
  description = "Project name, the second part of every resource name."
  type        = string
  default     = "tf202"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,14}$", var.project))
    error_message = "project must be 2 to 15 lowercase letters or digits, starting with a letter."
  }
}

variable "environment" {
  description = "Deployment environment."
  type        = string

  validation {
    condition     = contains(["dev", "test", "prod"], var.environment)
    error_message = "environment must be one of dev, test or prod."
  }
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "us-east-1"
}

variable "required_tags" {
  description = "Tags every resource must carry. Owner and CostCenter must be set and not blank."
  type        = map(string)

  validation {
    condition = alltrue([
      for key in ["Owner", "CostCenter"] :
      try(length(trimspace(var.required_tags[key])) > 0, false)
    ])
    error_message = "required_tags must include non-blank Owner and CostCenter values."
  }

  validation {
    condition     = alltrue([for key in keys(var.required_tags) : !startswith(lower(key), "aws:")])
    error_message = "Tag keys must not start with aws:, that prefix is reserved by AWS."
  }
}
```

`Project`, `Environment` and `ManagedBy` aren't variables you pass in as tags, because the code already knows them. `Owner` and `CostCenter` can't be inferred, so the caller must supply them and can't leave them blank. The `try()` makes a missing key count as a failure instead of crashing the expression.

### 4. Build names and tags in locals

```hcl
# main.tf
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
```

`default_tags` on the provider puts every tag in `local.tags` on every taggable resource that provider creates, including the ones inside the module. You didn't pass tags into the module, and you shouldn't have to. The merge order matters: the fixed keys come last, so a caller can't override `Environment` through `required_tags`.

Names come from `local.name_prefix`. Nobody types `acme-tf202-dev` into a resource. If the convention changes, you change one expression.

### 5. Add a resource group, then the checks

A resource group built on tags is a concrete payoff for tagging. It lists everything in one project and environment, and it's free. It's also a taggable resource that sits in the root module, which gives the tflint rule in step 7 something to inspect. Add this to `main.tf`:

```hcl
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
```

Validation covers what the caller passes in. It can't see what ends up on a resource. A `check` block can. It asserts something about real infrastructure and reports a warning, without blocking the apply:

```hcl
check "required_tags_present" {
  assert {
    condition = alltrue([
      for key in local.required_tag_keys : contains(keys(module.site.bucket_tags), key)
    ])
    error_message = "The site bucket is missing at least one of: ${join(", ", local.required_tag_keys)}."
  }
}
```

It reads `bucket_tags`, which is the bucket's `tags_all` attribute: its own tags merged with the provider's `default_tags`. If someone later adds a second provider alias without `default_tags` and moves the module onto it, this check fires. Checks are warnings by design. For a hard stop, put a `precondition` in a resource's `lifecycle` block, or rely on the validation above and tflint in CI.

Add the outputs and a tfvars file:

```hcl
# outputs.tf
output "bucket_name" {
  description = "Name of the content bucket, built from the naming convention."
  value       = module.site.bucket_name
}

output "url" {
  description = "HTTPS address of the site."
  value       = module.site.url
}

output "tags" {
  description = "The tags applied to every resource through default_tags."
  value       = local.tags
}
```

```hcl
# terraform.tfvars
environment = "dev"

required_tags = {
  Owner      = "platform-team"
  CostCenter = "1234"
}
```

### 6. Watch validation reject bad input

```bash
terraform init
terraform plan -var 'required_tags={Owner="platform-team"}'
```

The plan fails before it touches AWS, with `required_tags must include non-blank Owner and CostCenter values.` Try the other rules the same way:

```bash
terraform plan -var 'environment=staging'
terraform plan -var 'org=Acme-Corp'
terraform plan -var 'required_tags={Owner="x", CostCenter="1", "aws:cost"="y"}'
```

Each fails with the message you wrote. Good error messages are part of the lesson: they should say what's wrong and what's allowed, so nobody has to open the code.

### 7. Catch untagged resources with tflint

Validation and checks only see this configuration. tflint reads the code of every module in the repo, so it catches a resource added by someone who never touched your variables. The AWS ruleset has a rule, `aws_resource_missing_tags`, that understands provider `default_tags`.

Create `tflint.aws.hcl`:

```hcl
plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}

rule "aws_resource_missing_tags" {
  enabled = true
  tags    = ["Project", "Environment", "Owner", "CostCenter", "ManagedBy"]
}
```

The file isn't called `.tflint.hcl` because a plugin in that file would make a bare `tflint` run fail in every repo that hasn't run `tflint --init`, including the CI job that checks this repo's labs. In your own repo you can use the default name. Here you pass it explicitly:

```bash
tflint --config tflint.aws.hcl --init
tflint --config tflint.aws.hcl
```

The first command downloads the plugin. The second should print nothing and exit 0, because the resource group inherits all five tags from `default_tags`. Prove the rule works by requiring a sixth tag. Change the rule to `tags = ["Project", "Environment", "Owner", "CostCenter", "ManagedBy", "Team"]` and run it again. You should get a notice saying the resource is missing the tag `Team`. Revert the change.

Two things to know about this rule. It reports at notice severity, so use `--minimum-failure-severity=notice` in CI if you want it to fail the build. And it only judges resources in the module being linted, using the `default_tags` configured in that same module. A taggable resource inside `modules/static-site` has no provider block next to it, so tflint can't tell whether the caller supplies default tags. That's why the `check` block in step 5 exists: it covers what the lint can't.

### 8. Plan and apply

```bash
terraform plan
```

You should see the module's resources plus the resource group, and the plan shows each one's `tags_all` including all five keys. The summary should read `Plan: 8 to add, 0 to change, 0 to destroy.`: seven from the site and one for the group.

```bash
terraform apply
```

## Verify

Confirm the tags landed on the bucket, which is what a real audit would check:

```bash
aws s3api get-bucket-tagging --bucket "$(terraform output -raw bucket_name)"
```

The `TagSet` should hold all five keys with your values. Then list everything the resource group found by tag alone:

```bash
aws resource-groups list-group-resources --group "acme-tf202-dev-resources" \
    --query 'ResourceIdentifiers[].ResourceArn'
```

You should see the bucket and the distribution at least. Resource group results can lag a few minutes after creation.

## Turn tags into cost reports

Tags on a resource aren't automatically usable for billing. Each key has to be activated as a cost allocation tag, once per payer account, and data appears about a day later. In a member account of an organization the management account has to do it.

```bash
aws ce update-cost-allocation-tags-status \
    --cost-allocation-tags-status TagKey=Environment,Status=Active TagKey=Project,Status=Active \
        TagKey=CostCenter,Status=Active TagKey=Owner,Status=Active
```

A key only shows up in `aws ce list-cost-allocation-tags` after a resource has carried it, so run this after the apply. After activation, Cost Explorer can group by tag. In the console that's Cost Explorer, group by Tag, then pick `Environment`. From the CLI:

```bash
aws ce get-cost-and-usage \
    --time-period Start=2026-12-01,End=2026-12-31 \
    --granularity MONTHLY --metrics UnblendedCost \
    --group-by Type=TAG,Key=Environment
```

Use your own dates. Anything created before activation or without the tag lands in a group with an empty tag value, and the size of that group tells you how much of your bill nobody owns. Driving it to zero is the point of enforcing tags in code.

## Cleanup

```bash
terraform destroy
```

Cost allocation tag activation is free and can stay.

## Going further

- Add a `DataClassification` tag with an allowed list (`public`, `internal`, `confidential`) and enforce it with a validation block.
- Add a second provider alias for `us-west-2` with its own `default_tags` and see which resources the first block's tags don't reach.
- Write a `terraform test` file that asserts the plan's `tags_all` contains all five keys. TF-203 shows how to run plan-mode tests without credentials.
- Tag the account itself with an AWS Organizations tag policy so non-Terraform resources follow the same keys.
