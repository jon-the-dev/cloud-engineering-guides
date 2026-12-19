# TF-103: Variables, outputs and locals

You turn hardcoded values into inputs, build names from one place, and expose results as outputs. Then you use all three to deploy the running example for the rest of the track: a static website in a private S3 bucket, served by CloudFront.

## Objectives

- Declare typed variables with defaults and validation rules
- Set values through `terraform.tfvars`, `-var-file`, `-var` and environment variables, and predict which wins
- Use `locals` to build names once and reuse them
- Deploy a private bucket behind CloudFront using Origin Access Control, and read its URL from an output

## Prerequisites

- [TF-102: Providers and version pinning](./tf-102-providers-versions.md)
- Code: [`labs/terraform/tf-103-variables-outputs`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/terraform/tf-103-variables-outputs)

## Cost

About $0.00 for a day of testing. The bucket holds two tiny files, and CloudFront's free tier covers far more traffic than you'll send. Nothing here bills by the hour. Still run the cleanup: a forgotten distribution is clutter and a forgotten bucket is a naming conflict.

!!! warning "CloudFront is slow"
    Creating a distribution takes 3 to 10 minutes, and deleting one takes about as long. Terraform will sit on `Still creating...` while it waits. That's normal. Don't cancel the run.

## Steps

### 1. Set up the directory and the site content

The site is the page from `labs/website` in this repo. Copy it into your lab directory so the lab doesn't depend on files outside it.

```bash
mkdir tf-103 && cd tf-103
cp -r /path/to/cloud-engineering-guides/labs/website ./website
ls website
```

You should see `error.html` and `index.html`. Replace the path with wherever you cloned the repo.

### 2. Declare variables

Create `versions.tf` with the same `terraform` block you wrote in TF-102, at the version you ended on:

```hcl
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

Create `variables.tf`. Every variable has a `type` and a `description`. A variable with no `default`, like `environment`, must be supplied by the caller, which is what you want for a value that should never be guessed.

```hcl
variable "region" {
  description = "AWS region for the bucket. CloudFront itself is global."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project name, used in resource names and the Project tag."
  type        = string
  default     = "labs-tf103"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{2,20}$", var.project))
    error_message = "project must be 3-21 characters: lowercase letters, digits and hyphens, starting with a letter."
  }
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
  description = "CloudFront price class. PriceClass_100 serves from the cheapest edge locations."
  type        = string
  default     = "PriceClass_100"

  validation {
    condition     = contains(["PriceClass_100", "PriceClass_200", "PriceClass_All"], var.price_class)
    error_message = "price_class must be PriceClass_100, PriceClass_200 or PriceClass_All."
  }
}

variable "website_dir" {
  description = "Directory holding the files to upload. Relative paths resolve from where you run terraform."
  type        = string
  default     = "website"
}
```

Validation fails at plan time with your message, before anything reaches AWS. A bad bucket name caught here costs seconds. Caught by the S3 API, it costs a failed apply halfway through.

Terraform's other types are `number`, `bool`, `list(string)`, `map(string)` and `object({...})`. You'll use them as the interfaces get richer.

### 3. Build names in locals

A local is a named expression. It isn't an input: callers can't set it. Use it to compute a value once and use it in many places.

Create `locals.tf`:

```hcl
locals {
  name_prefix = "${var.project}-${var.environment}"
  bucket_name = "${local.name_prefix}-${data.aws_caller_identity.current.account_id}-${var.region}"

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

`fileset` lists every file under `website_dir`. `content_types` maps extensions to MIME types, because S3 serves objects as `binary/octet-stream` unless told otherwise and a browser would download your page instead of showing it.

### 4. Write the infrastructure

Create `main.tf`. It's long, so read it in four parts as you type it. First the provider and the private bucket:

```hcl
provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "tf-103"
      ManagedBy   = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}

data "aws_cloudfront_cache_policy" "optimized" {
  name = "Managed-CachingOptimized"
}

resource "aws_s3_bucket" "site" {
  bucket        = local.bucket_name
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "site" {
  bucket = aws_s3_bucket.site.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
```

`force_destroy = true` lets `terraform destroy` delete a bucket that still holds files. That's right for a lab and wrong for data you care about. The cache policy is an AWS-managed one, looked up by name so you don't paste in an opaque ID.

Next, Origin Access Control and the distribution. OAC makes CloudFront sign its requests to S3, so the bucket can stay fully private and still serve the site.

```hcl
resource "aws_cloudfront_origin_access_control" "site" {
  name                              = local.name_prefix
  description                       = "Lets CloudFront sign requests to the ${local.name_prefix} bucket."
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_distribution" "site" {
  enabled             = true
  comment             = local.name_prefix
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
```

S3 answers `403`, not `404`, for a missing key when the caller can't list the bucket. The `custom_error_response` turns that into a proper 404 with your error page.

Then the bucket policy. It lets one specific distribution, and nothing else, read objects:

```hcl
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
```

The `SourceArn` condition matters. Without it, any CloudFront distribution in any account could be pointed at your bucket. Terraform works out the order (distribution before policy, because the policy refers to the distribution's ARN) from the references. The explicit `depends_on` covers the one ordering the references don't show.

Last, upload the files. `for_each` creates one object per file, keyed by its path, and `etag` makes Terraform re-upload a file when its content changes.

```hcl
resource "aws_s3_object" "website" {
  for_each = local.website_files

  bucket       = aws_s3_bucket.site.id
  key          = each.value
  source       = "${var.website_dir}/${each.value}"
  etag         = filemd5("${var.website_dir}/${each.value}")
  content_type = lookup(local.content_types, reverse(split(".", each.value))[0], "application/octet-stream")
}
```

### 5. Add outputs

Create `outputs.tf`. Outputs print after apply, and other configurations can read them.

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

### 6. Set values and learn the precedence

Right now `environment` has no value, so `plan` would prompt for it. Try it:

```bash
terraform init
terraform plan
```

Type `staging` when it asks. The plan fails with your validation message. That's the check working.

Prompting is for experiments. Real runs supply values from files. Create `terraform.tfvars`, which Terraform loads automatically:

```hcl
region      = "us-east-1"
project     = "labs-tf103"
environment = "dev"
```

Commit a `terraform.tfvars.example` like this one and keep the real file out of git if it ever holds anything sensitive. This one doesn't, and a rule of this track is that secrets never go in tfvars at all.

From lowest to highest precedence, Terraform takes a variable's value from:

1. The `default` in the variable block
2. Environment variables named `TF_VAR_<name>`
3. `terraform.tfvars`, then `terraform.tfvars.json`
4. Any `*.auto.tfvars` file
5. `-var-file` and `-var` flags, in the order given on the command line

Prove it to yourself. Each of these overrides the one before it:

```bash
terraform plan                                    # uses terraform.tfvars: dev
TF_VAR_environment=prod terraform plan            # the env var loses to the file
terraform plan -var environment=prod              # the flag wins
```

Read the `Environment` tag in each plan. The first two show `dev`, the third `prod`. Environment variables sit below `terraform.tfvars`, which surprises most people the first time.

This is also how one codebase serves two environments: same code, a different `-var-file` for each. The 200 level builds that out properly. For now, just run `dev`.

### 7. Apply

```bash
terraform apply
```

The plan should end with `Plan: 7 to add, 0 to change, 0 to destroy.`: the bucket, its public access block, the OAC, the distribution, the bucket policy and the two files. Read it, type `yes`, and wait. The distribution is the slow part.

When it finishes you'll see your three outputs.

## Verify

```bash
URL=$(terraform output -raw site_url)
curl -s "$URL"
curl -s -o /dev/null -w "%{http_code}\n" "$URL/does-not-exist"
curl -s -o /dev/null -w "%{http_code}\n" "https://$(terraform output -raw bucket_name).s3.amazonaws.com/index.html"
```

The first command prints the page, including `It works`. The second prints `404`, served from your error page. The third tries to read the bucket directly, bypassing CloudFront, and should print `403`: the bucket is private.

If the first command returns an error or a `403`, wait a minute. The distribution can report as deployed a little before every edge location has your origin settings.

Open the URL in a browser too. Then change a word in `website/index.html`, run `terraform apply`, and watch Terraform plan one object update. CloudFront may serve the old copy until its cache expires. The CI/CD track covers invalidating it as part of a deploy.

## Cleanup

```bash
terraform destroy
```

Expect it to take several minutes again while CloudFront removes the distribution. You should see `Destroy complete!` with all resources listed as destroyed.

## Going further

- Add a `tags` variable of type `map(string)` and merge it into `default_tags` with `merge()`.
- Make `website_dir` fail validation if the directory has no `index.html`. Hint: `fileexists()`.
- Run `terraform console` and evaluate `local.website_files` and `local.content_types["html"]`.
