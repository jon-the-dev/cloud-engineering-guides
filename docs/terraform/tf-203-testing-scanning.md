# TF-203: Testing and scanning

You'll put five automated checks in front of every Terraform change: format and validate, tflint, `terraform test`, trivy and checkov. All five run without AWS credentials and finish in seconds, so they belong on every commit and every pull request. They catch different mistakes, and you'll see what each one catches by breaking something on purpose.

## Objectives

- Run `terraform fmt`, `terraform validate` and tflint with the AWS ruleset
- Write plan-mode tests with `terraform test` and a mocked provider, and prove they fail when the code is wrong
- Scan Terraform with trivy and checkov, read a finding, and fix it
- Suppress a finding in the code with a written reason and an expiry
- Run all of it automatically with pre-commit

## Prerequisites

- [Prerequisites](../getting-started/prerequisites.md)
- Labs TF-101 through TF-105, and TF-201
- Installed and on your path: [tflint](https://github.com/terraform-linters/tflint), [trivy](https://trivy.dev/), [checkov](https://www.checkov.io/) and [pre-commit](https://pre-commit.com/)
- Code: [`labs/terraform/tf-203-testing-scanning`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/terraform/tf-203-testing-scanning). The directory holds the finished state. The unfixed module is kept in `baseline/` so you can reproduce the starting point.

## Cost

Nothing. No step in this lab creates AWS resources, and none needs credentials. The tests use a mocked provider, and the scanners read files.

## What each check is for

Each tool answers a different question, and none replaces another.

| Check | Question it answers | Needs credentials |
| --- | --- | --- |
| `terraform fmt` | Is the code formatted the standard way? | No |
| `terraform validate` | Is the configuration valid HCL with the right argument names and types? | No |
| tflint | Does the code use values AWS will reject, or break a house rule? | No |
| `terraform test` | Does the module behave the way I claim it does? | Not in plan mode with a mock |
| trivy and checkov | Is the infrastructure configured insecurely? | No |

`validate` can't tell that `instance_type = "t3.mircro"` doesn't exist. tflint can. tflint can't tell that your bucket is unencrypted. trivy can. trivy can't tell that your naming convention broke. A test can.

## Steps

### 1. Set up

```bash
mkdir -p ~/tf-203/modules && cd ~/tf-203
cp -r /path/to/cloud-engineering-guides/labs/terraform/tf-203-testing-scanning/baseline/static-site modules/static-site
cp -r /path/to/cloud-engineering-guides/labs/terraform/tf-203-testing-scanning/website .
```

The module is the static site from TF-105 in its unfixed form. You'll harden it as you go. Create the root configuration that uses it:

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
variable "project" {
  description = "Project name, used in resource names and the Project tag."
  type        = string
  default     = "tf203"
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
```

```hcl
# main.tf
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
}
```

```hcl
# outputs.tf
output "url" {
  description = "HTTPS address of the site."
  value       = module.site.url
}

output "bucket_name" {
  description = "Name of the private content bucket."
  value       = module.site.bucket_name
}
```

```hcl
# terraform.tfvars
environment = "dev"
```

### 2. Format and validate

```bash
terraform fmt -check -recursive -diff
terraform init -backend=false
terraform validate
```

`fmt -check` exits non-zero and prints a diff if any file isn't formatted, which is what you want in CI. Locally, drop `-check` and it fixes the files. `init -backend=false` downloads providers without touching a state backend, which is all `validate` needs. It should print `Success! The configuration is valid.`

### 3. Lint with tflint and the AWS ruleset

A bare `tflint` run only applies the Terraform language rules. The AWS ruleset adds checks that know AWS: valid instance types, valid S3 bucket names, deprecated arguments. It's a plugin, so it needs a config file and a one-time download.

Create `tflint.aws.hcl`:

```hcl
plugin "aws" {
  enabled = true
  version = "0.50.0"
  source  = "github.com/terraform-linters/tflint-ruleset-aws"
}
```

The file isn't named `.tflint.hcl`, because a plugin in the default config file makes a bare `tflint` run fail wherever `tflint --init` hasn't run. CI for this repo runs a bare `tflint --recursive`. In your own repository, use the default name and run `tflint --init` in CI.

```bash
tflint --config tflint.aws.hcl --init
tflint --config "$(pwd)/tflint.aws.hcl" --recursive
```

Use an absolute path for the config with `--recursive`, because tflint resolves a relative path inside each directory it visits. Both commands should finish with no output on the finished code. See what a finding looks like by adding a file with a mistake `terraform validate` can't catch:

```hcl
# bad.tf
resource "aws_s3_bucket" "bad" {
  bucket = "x"
}
```

```bash
tflint --config tflint.aws.hcl
```

You should get an error from the `aws_s3_bucket_name` rule: bucket names must be between 3 and 63 characters. Delete `bad.tf` before you continue.

### 4. Test the module with `terraform test`

Tests assert facts about the code. A test in plan mode runs `terraform plan` and checks the result, so it never creates anything. A mocked provider, declared with `mock_provider`, answers every AWS call with fake data, so it needs no credentials and no network. That makes it fast enough to run on every commit.

Tests for a module live in the module. Create `modules/static-site/tests/site.tftest.hcl`:

```hcl
# Plan-mode tests with a mocked AWS provider: no credentials, no resources created.
# Run from this directory with: terraform init -backend=false && terraform test
mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

variables {
  name        = "demo-dev"
  content_dir = "../../website"
}

run "bucket_name_follows_convention" {
  command = plan

  assert {
    condition     = aws_s3_bucket.site.bucket == "demo-dev-123456789012"
    error_message = "Bucket name should be <name>-<account id>, got ${aws_s3_bucket.site.bucket}."
  }
}

run "bucket_is_fully_private" {
  command = plan

  assert {
    condition = alltrue([
      aws_s3_bucket_public_access_block.site.block_public_acls,
      aws_s3_bucket_public_access_block.site.block_public_policy,
      aws_s3_bucket_public_access_block.site.ignore_public_acls,
      aws_s3_bucket_public_access_block.site.restrict_public_buckets,
    ])
    error_message = "All four public access block settings must be true."
  }
}

run "every_file_in_the_content_dir_is_uploaded" {
  command = plan

  assert {
    condition     = toset(keys(aws_s3_object.site)) == toset(["index.html", "error.html"])
    error_message = "Expected index.html and error.html to be uploaded."
  }
}

run "versioning_is_off_unless_asked_for" {
  command = plan

  assert {
    condition     = length(aws_s3_bucket_versioning.site) == 0
    error_message = "Versioning resource should not exist by default."
  }
}

run "versioning_turns_on" {
  command = plan

  variables {
    versioning_enabled = true
  }

  assert {
    condition     = length(aws_s3_bucket_versioning.site) == 1
    error_message = "Versioning resource should exist when versioning_enabled is true."
  }
}

run "rejects_unknown_price_class" {
  command = plan

  variables {
    price_class = "PriceClass_Free"
  }

  expect_failures = [var.price_class]
}
```

Notice two things. The mock supplies `aws_caller_identity` because the module builds the bucket name from the account ID, and it supplies valid JSON for the policy document because the mock would otherwise return a random string, which the bucket policy rejects. And the assertions only use values known at plan time. `aws_s3_bucket.site.bucket` is set from your inputs, so it's known. `aws_s3_bucket.site.id` isn't known until apply, and a plan-mode test on it fails with "Unknown condition value".

There's deliberately no test for encryption yet, because the module doesn't encrypt the bucket. You'll find that out from a scanner in step 5 and add the test in step 6. Run the tests:

```bash
cd modules/static-site
terraform init -backend=false
terraform test
```

All six runs should pass. Now prove the other tests catch a regression. In `modules/static-site/main.tf` change `block_public_acls = true` to `false`, and run `terraform test` again. The `bucket_is_fully_private` run fails and prints each of the four settings with its value, so you can see which one is wrong:

```text
    │ aws_s3_bucket_public_access_block.site.block_public_acls is false
    │ aws_s3_bucket_public_access_block.site.block_public_policy is true
```

Change it back. A test you've never seen fail is a test you can't trust.

The last test uses `expect_failures` to confirm that a validation rule rejects bad input. It passes when the plan fails in the way you named, which is how you test your guard rails.

Add a root-level test too. Create `tests/environment.tftest.hcl` in the root directory:

```hcl
mock_provider "aws" {
  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
}

run "accepts_known_environments" {
  command = plan

  variables {
    environment = "prod"
  }
}

run "rejects_unknown_environment" {
  command = plan

  variables {
    environment = "staging"
  }

  expect_failures = [var.environment]
}
```

```bash
cd ~/tf-203
terraform test
```

You should see both runs pass.

### 5. Scan for insecure configuration

tflint and tests check what you thought to check. A scanner carries a library of rules written by people who've seen the same mistakes many times. Run both of the common ones against the root, which also scans the module it calls:

```bash
trivy config .
checkov -d . --framework terraform --quiet --compact
```

trivy reports six findings and checkov five. Read the trivy ones first, because each includes the rule ID, a severity, an explanation, and the exact lines:

| Rule | Severity | What it says |
| --- | --- | --- |
| AVD-AWS-0088 | High | Bucket does not have encryption enabled |
| AVD-AWS-0132 | High | Bucket does not encrypt data with a customer managed key |
| AVD-AWS-0011 | High | CloudFront distribution does not use a WAF |
| AVD-AWS-0010 | Medium | CloudFront distribution has no access logging |
| AVD-AWS-0090 | Medium | Bucket does not have versioning enabled |
| AVD-AWS-0089 | Low | Bucket has logging disabled |

checkov flags overlapping things under different IDs: `CKV_AWS_68` (no WAF), `CKV_AWS_86` (no access logging), `CKV_AWS_174` (the default CloudFront certificate allows old TLS versions), `CKV_AWS_310` (no origin failover) and `CKV_AWS_374` (no geo restriction). The exact set depends on the tool versions you run.

Don't try to make the list empty by reflex. For each finding decide one of three things: fix it, accept it with a reason, or find out it doesn't apply. You'll do the first two now.

### 6. Fix a finding

AVD-AWS-0088 is high severity and a real gap. S3 now encrypts new objects with a bucket-owned key by default, but the scanner wants it stated in code, and stating it means a later change can't quietly turn it off. The fix is one resource. Add it to `modules/static-site/main.tf`, after the bucket:

```hcl
resource "aws_s3_bucket_server_side_encryption_configuration" "site" {
  bucket = aws_s3_bucket.site.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}
```

AVD-AWS-0090 (versioning) is also worth fixing. The module already has a switch, so turn it on in the root `main.tf`, because a site's content is recoverable from git but an accidental overwrite is still annoying:

```hcl
module "site" {
  source = "./modules/static-site"

  name          = "${var.project}-${var.environment}"
  content_dir   = "${path.root}/website"
  force_destroy = var.environment != "prod"

  versioning_enabled = true
}
```

Now pin the fix with a test, so nobody can remove it unnoticed. Add this run to `modules/static-site/tests/site.tftest.hcl`, after `bucket_is_fully_private`:

```hcl
run "bucket_is_encrypted" {
  command = plan

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.site.rule).apply_server_side_encryption_by_default[0].sse_algorithm == "AES256"
    error_message = "The bucket must have default server-side encryption."
  }
}
```

Run the module tests (seven runs now) and scan again:

```bash
(cd modules/static-site && terraform test)
trivy config .
```

AVD-AWS-0088 and AVD-AWS-0090 are gone. The encryption finding AVD-AWS-0132, which wants a customer managed KMS key, now points at the new encryption resource instead of the bucket. That detail matters in the next step, because a suppression has to sit on the resource the finding names.

### 7. Suppress a finding, with a reason

The findings that remain are real tradeoffs, not bugs:

- AVD-AWS-0011 and `CKV_AWS_68` (WAF): AWS WAF bills per web ACL and per request, and this site has no users yet.
- AVD-AWS-0132 (customer managed key): a KMS key costs $1 a month, and the bucket holds public content that's also in git.
- AVD-AWS-0010, AVD-AWS-0089, `CKV_AWS_86` (access logs): logs need a second bucket to land in.
- `CKV_AWS_174`, `CKV_AWS_310`, `CKV_AWS_374`: the default CloudFront certificate can't enforce TLS 1.2 (that needs a custom domain and an ACM certificate), there's one origin so nothing to fail over to, and a public site doesn't want a geo restriction.

You suppress with a comment, in the code, next to the resource. trivy reads `#trivy:ignore:<rule>` on the line directly above the resource block. checkov reads `#checkov:skip=<rule>:<reason>` inside the block. Put the reason where the next reader will see it. In `modules/static-site/main.tf`, annotate the bucket, the encryption resource and the distribution:

```hcl
# AVD-AWS-0089: access logs need a second bucket to receive them. The content is public and
# the source of truth is git. Revisit when real traffic needs auditing.
#trivy:ignore:AVD-AWS-0089
resource "aws_s3_bucket" "site" {
  bucket        = local.bucket_name
  force_destroy = var.force_destroy
}

# AVD-AWS-0132: a customer managed KMS key costs $1 a month per key and the site holds only
# public content. SSE-S3 is enough. Revisit if the bucket ever stores non-public data.
#trivy:ignore:AVD-AWS-0132
resource "aws_s3_bucket_server_side_encryption_configuration" "site" {
  bucket = aws_s3_bucket.site.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}
```

And above the distribution:

```hcl
# AVD-AWS-0011: AWS WAF bills per web ACL and per request, and this site has no users yet.
# Revisit before real traffic arrives.
# AVD-AWS-0010: distribution access logs need a log bucket. Revisit with the S3 logging
# decision above.
#trivy:ignore:AVD-AWS-0011
#trivy:ignore:AVD-AWS-0010
resource "aws_cloudfront_distribution" "site" {
  #checkov:skip=CKV_AWS_68:WAF costs money and the site has no users yet
  #checkov:skip=CKV_AWS_86:Access logging needs a log bucket, see the S3 logging decision
  #checkov:skip=CKV_AWS_174:The default CloudFront certificate cannot enforce TLS 1.2, a custom domain with an ACM certificate can
  #checkov:skip=CKV_AWS_310:A single S3 origin has nothing to fail over to
  #checkov:skip=CKV_AWS_374:Public site, no geo restriction wanted
  enabled = true
  # ...the rest of the resource is unchanged
}
```

Run both scanners again. trivy prints no failures, and checkov reports zero failed checks and five skipped:

```bash
trivy config .
checkov -d . --framework terraform --quiet --compact
```

A suppression with no reason is a finding someone gave up on. Treat these rules as the house standard: every suppression names the rule, says why in plain words, and says what would change the decision. Reviewers should reject one that doesn't.

trivy can also expire a suppression: `#trivy:ignore:AVD-AWS-0011:exp:2027-06-30`. After that date the finding comes back and fails the build, which forces someone to decide again. Try it with a date in the past and the WAF finding returns. Use it for risks you've accepted for now.

The two policy choices in this lab (no WAF and no customer managed key) match a cost-first posture: pay for them once there's revenue or sensitive data. Your organization may decide differently, and the point is that the decision is written down where the scanner and the reviewer can both see it.

### 8. Run it all on every commit with pre-commit

Checks nobody has to remember to run are the ones that run. Create `.pre-commit-config.yaml` at the root of your repository:

```yaml
repos:
  - repo: https://github.com/antonbabenko/pre-commit-terraform
    rev: v1.110.0
    hooks:
      - id: terraform_fmt
      - id: terraform_validate
      - id: terraform_tflint
        args:
          - --args=--config=__GIT_WORKING_DIR__/tflint.aws.hcl
      - id: terraform_trivy
        args:
          - --args=--severity=HIGH,CRITICAL
      - id: terraform_checkov
        args:
          - --args=--quiet
          - --args=--compact

  - repo: local
    hooks:
      - id: terraform_test
        name: terraform test
        entry: terraform test
        language: system
        files: \.(tf|tftest\.hcl)$
        pass_filenames: false
```

The last hook runs `terraform test` in the root directory. If you keep module tests inside a module, as you did here, add a second local hook that changes into the module first, or run those from CI. Install and run it:

```bash
pre-commit install
pre-commit run --all-files
```

From now on a commit that breaks formatting, fails validation, trips a lint rule, fails a test, or adds an unexplained high-severity finding is blocked before it leaves your machine. The first run downloads the hook environments, so expect it to take a minute.

Pre-commit can be skipped with `git commit --no-verify`, so it's a convenience for you and not a gate. The gate is the same set of commands in CI, where a pull request can't merge until they pass. The CI/CD track builds that pipeline.

## Verify

From the root of the finished lab directory, or your own copy of it:

```bash
terraform fmt -check -recursive
terraform validate
tflint --config "$(pwd)/tflint.aws.hcl" --recursive
terraform test
(cd modules/static-site && terraform test)
trivy config .
checkov -d . --framework terraform --quiet --compact
```

Every command should exit zero. The module tests report `7 passed, 0 failed`, the root tests report `2 passed, 0 failed`, trivy lists no failures, and checkov ends with `Failed checks: 0` and `Skipped checks: 5`.

## Cleanup

Nothing was created in AWS. Remove the local working files if you like:

```bash
rm -rf ~/tf-203
```

## Going further

- Add a test that sets `price_class` to `PriceClass_All` and asserts the distribution uses it.
- Add `--minimum-failure-severity=warning` to the tflint run and fix whatever the Terraform ruleset reports.
- Write a custom checkov policy that fails any `aws_s3_bucket` without a `Project` tag.
- Replace `mock_provider` in one test with `command = apply` against a sandbox account, and compare how long each takes. Decide which tests need the real thing.
