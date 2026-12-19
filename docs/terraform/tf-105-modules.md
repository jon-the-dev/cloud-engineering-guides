# TF-105: Modules

The website code from TF-103 and TF-104 works, but it's one directory of resources you'd have to copy to build a second site. You move it into a module with a small, deliberate interface, then call it from a root module that does only wiring: the provider, the backend, the tags, and one `module` block.

## Objectives

- Split a configuration into a reusable child module and a thin root module
- Design a module interface: required inputs, optional inputs with defaults, and outputs
- Call a module by local path, and know how git tags and the Terraform Registry version one
- Say when a module isn't worth writing

## Prerequisites

- [TF-104: Remote state](./tf-104-remote-state.md), including a state bucket (or use local state by deleting the `backend` block)
- Code: [`labs/terraform/tf-105-modules`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/terraform/tf-105-modules)

## Cost

The same as TF-103: effectively $0.00, with nothing billing by the hour. CloudFront still takes several minutes to create and to delete.

## What a module is

Every Terraform directory is already a module. The one you run `terraform apply` in is the root module. A child module is another directory you call with a `module` block, passing inputs and reading outputs. Nothing more.

A good module hides detail and exposes decisions. The static site has a dozen resources, but a caller should only need to say what to call it, where the files are and how much to spend on CloudFront. Everything else (OAC, the bucket policy, the content-type table) is the module's business.

## Steps

### 1. Start clean

Destroy the TF-104 website if it's still deployed, so you aren't moving resources between state addresses (the 200 level covers refactoring live infrastructure with `moved` blocks). Then lay out the new directory:

```bash
mkdir -p tf-105/modules/static-site && cd tf-105
cp -r /path/to/tf-104/static-site/website ./website
```

The final layout:

```text
tf-105/
├── main.tf              # provider + the module call
├── variables.tf
├── outputs.tf
├── versions.tf          # terraform block and backend
├── website/
└── modules/
    └── static-site/
        ├── main.tf
        ├── variables.tf
        ├── locals.tf
        ├── outputs.tf
        └── versions.tf
```

### 2. Write the module's interface first

Start with what callers see. Create `modules/static-site/variables.tf`:

```hcl
variable "name_prefix" {
  description = "Prefix for resource names, for example \"myapp-dev\". Lowercase letters, digits and hyphens."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,30}$", var.name_prefix))
    error_message = "name_prefix must be 3-31 characters: lowercase letters, digits and hyphens, starting with a letter."
  }
}

variable "website_dir" {
  description = "Directory of files to upload to the site."
  type        = string
}

variable "price_class" {
  description = "CloudFront price class."
  type        = string
  default     = "PriceClass_100"

  validation {
    condition     = contains(["PriceClass_100", "PriceClass_200", "PriceClass_All"], var.price_class)
    error_message = "price_class must be PriceClass_100, PriceClass_200 or PriceClass_All."
  }
}

variable "force_destroy" {
  description = "Let terraform destroy delete the bucket even when it holds objects."
  type        = bool
  default     = false
}
```

Compare this with TF-103. The module has no `region`, no `project`, no `environment`. It takes one `name_prefix` and the caller decides how to build it. `force_destroy` defaults to `false`: a module should be safe unless the caller opts into danger. Two required inputs, two optional.

Create `modules/static-site/outputs.tf`. Outputs are the other half of the interface:

```hcl
output "site_url" {
  description = "HTTPS URL of the site."
  value       = "https://${aws_cloudfront_distribution.site.domain_name}"
}

output "bucket_name" {
  description = "Name of the private bucket holding the site files."
  value       = aws_s3_bucket.site.id
}

output "distribution_id" {
  description = "CloudFront distribution ID, needed for cache invalidations."
  value       = aws_cloudfront_distribution.site.id
}
```

### 3. Move the resources into the module

Create `modules/static-site/versions.tf`. A module declares which providers it needs but doesn't configure them, and it uses a range so it doesn't fight its caller's pin:

```hcl
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.0, < 7.0"
    }
  }
}
```

Create `modules/static-site/locals.tf`. The bucket name now comes from the caller's prefix plus the account and region, which the module looks up for itself:

```hcl
locals {
  bucket_name   = "${var.name_prefix}-${data.aws_caller_identity.current.account_id}-${data.aws_region.current.region}"
  website_files = fileset(var.website_dir, "**")

  content_types = {
    html = "text/html"
    css  = "text/css"
    js   = "application/javascript"
    json = "application/json"
    svg  = "image/svg+xml"
    png  = "image/png"
    ico  = "image/x-icon"
    txt  = "text/plain"
  }
}
```

Create `modules/static-site/main.tf` by copying the resources from TF-103's `main.tf` with three changes: delete the `provider "aws"` block, add `data "aws_region" "current" {}` next to the caller-identity lookup, and replace `local.name_prefix` with `var.name_prefix` and `force_destroy = true` with `force_destroy = var.force_destroy`. The result:

```hcl
data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

resource "aws_s3_bucket" "site" {
  bucket        = local.bucket_name
  force_destroy = var.force_destroy
}

resource "aws_s3_bucket_public_access_block" "site" {
  bucket = aws_s3_bucket.site.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_cloudfront_origin_access_control" "site" {
  name                              = var.name_prefix
  description                       = "Lets CloudFront sign requests to the ${var.name_prefix} bucket."
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_distribution" "site" {
  enabled             = true
  comment             = var.name_prefix
  default_root_object = "index.html"
  price_class         = var.price_class

  origin {
    domain_name              = aws_s3_bucket.site.bucket_regional_domain_name
    origin_id                = "s3-${local.bucket_name}"
    origin_access_control_id = aws_cloudfront_origin_access_control.site.id
  }

  default_cache_behavior {
    target_origin_id       = "s3-${local.bucket_name}"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true
    cache_policy_id        = data.aws_cloudfront_cache_policy.optimized.id
  }

  custom_error_response {
    error_code         = 403
    response_code      = 404
    response_page_path = "/error.html"
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }
}

data "aws_iam_policy_document" "site" {
  statement {
    sid       = "AllowCloudFrontRead"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.site.arn}/*"]

    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.site.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "site" {
  bucket = aws_s3_bucket.site.id
  policy = data.aws_iam_policy_document.site.json

  depends_on = [aws_s3_bucket_public_access_block.site]
}

resource "aws_s3_object" "website" {
  for_each = local.website_files

  bucket       = aws_s3_bucket.site.id
  key          = each.value
  source       = "${var.website_dir}/${each.value}"
  etag         = filemd5("${var.website_dir}/${each.value}")
  content_type = lookup(local.content_types, reverse(split(".", each.value))[0], "application/octet-stream")
}
```

The module never sets tags. Resources inside a module inherit the caller's provider, including its `default_tags`, so every resource here gets the Project and Environment tags from the root module with no extra code. That's the main reason the provider block stays in the root.

### 4. Write the root module

The root is now short. Create `versions.tf` with the same backend as TF-104, under a new key:

```hcl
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
```

Create `variables.tf`:

```hcl
variable "region" {
  description = "AWS region for the bucket. CloudFront itself is global."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project name, used in resource names and the Project tag."
  type        = string
  default     = "labs-tf105"
}

variable "environment" {
  description = "Environment name, used in resource names and the Environment tag."
  type        = string

  validation {
    condition     = contains(["dev", "prod"], var.environment)
    error_message = "environment must be \"dev\" or \"prod\"."
  }
}

variable "price_class" {
  description = "CloudFront price class."
  type        = string
  default     = "PriceClass_100"
}
```

Create `main.tf`. This is the whole root:

```hcl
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
```

Create `outputs.tf`. A module's outputs aren't visible from the CLI until the root re-exports them:

```hcl
output "site_url" {
  description = "HTTPS URL of the site."
  value       = module.site.site_url
}

output "bucket_name" {
  description = "Name of the private bucket holding the site files."
  value       = module.site.bucket_name
}

output "distribution_id" {
  description = "CloudFront distribution ID."
  value       = module.site.distribution_id
}
```

Add `terraform.tfvars` (`environment = "dev"`) and a `backend.hcl` pointing at your TF-104 state bucket, the same way as before.

### 5. Init, plan, apply

```bash
terraform init -backend-config=backend.hcl
terraform plan
terraform apply
```

`init` also installs the module, which for a local path just records it. In the plan, every resource address now starts with `module.site.`, for example `module.site.aws_s3_bucket.site`. That prefix is why you had to destroy first: Terraform sees `aws_s3_bucket.site` and `module.site.aws_s3_bucket.site` as two different resources. The apply creates the same seven resources as TF-103, and the distribution takes several minutes.

### 6. Use the module twice

The point of a module is reuse. Add a second call to `main.tf`:

```hcl
module "docs" {
  source = "./modules/static-site"

  name_prefix   = "${var.project}-${var.environment}-docs"
  website_dir   = "${path.module}/website"
  force_destroy = true
}
```

Run `terraform plan`. You get another seven resources under `module.docs.`, with no copied code. Don't apply it unless you want a second distribution. Delete the block again.

### 7. Version a module

A local path (`./modules/static-site`) is for a module that lives in the same repo and changes with it. Once other repos need it, you publish it and callers pin a version. There are two common ways.

From git, with a tag as the version:

```hcl
module "site" {
  source = "git::https://github.com/your-org/terraform-aws-static-site.git?ref=v1.2.0"

  name_prefix = "${var.project}-${var.environment}"
  website_dir = "${path.module}/website"
}
```

Tag a release with `git tag v1.2.0 && git push origin v1.2.0`. Callers upgrade by changing `ref` and reading the plan. Use semantic versioning: a patch for fixes, a minor for new optional inputs, a major for anything that renames an input or forces resources to be replaced.

From a registry (the public Terraform Registry, or a private one), with a `version` argument. Public modules must live in a GitHub repo named `terraform-<PROVIDER>-<NAME>`:

```hcl
module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.0"

  # inputs...
}
```

Never leave a registry or git module unpinned. An unpinned `ref=main` means a teammate's `init` can pull a different module than yours, which is the problem the provider lock file solved in TF-102.

### 8. Know when not to write a module

A module is a commitment: an interface to document, version and keep stable. Skip it when:

1. You'd use it once. Three similar resources in one directory are fine.
2. It wraps a single resource and renames its arguments. You've added a layer and removed no work.
3. You're guessing at future needs. Write the second copy first. Extract the module when the third makes the duplication hurt, and you know which parts actually vary.
4. The inputs grow to mirror every argument of the resources inside. At that point callers might as well write the resources.

Reach for a module when a group of resources always travels together and the caller shouldn't need to know how it's wired. The static site meets that test. Also look in the public registry before writing your own for common things like a VPC.

## Verify

```bash
terraform output site_url
terraform state list
curl -s "$(terraform output -raw site_url)"
```

`state list` should show every address beginning with `module.site.` (plus the data sources). The `curl` should print the `It works` page. Run `terraform plan` once more and expect `No changes.`

## Cleanup

```bash
terraform destroy
```

Expect several minutes for CloudFront. If you finished TF-104's cleanup, the state bucket is already gone, so destroy this lab first or switch it to local state. If you're done with the track, also remove the state bucket by running `terraform destroy` in TF-104's `bootstrap` directory.

## Going further

- Add an optional `index_document` input with a default of `index.html`, and use it in the module.
- Add an `aliases` input and make the module accept a custom domain only when the caller passes one. Notice how many other arguments you must change at once, and what that says about the module boundary.
- Write a `README.md` in the module directory documenting inputs and outputs. The `labs/terraform/tf-105-modules/modules/static-site/README.md` file is a reference.
