# TF-102: Providers and version pinning

Terraform and its providers release new versions all the time, and a new version can change what a plan does. You pin both so that you, your teammate and your pipeline all run the same code and get the same plan. You also tag every resource from one place, and you practice upgrading a provider on purpose.

## Objectives

- Pin `required_version` and `required_providers` with the right constraint operators
- Explain what `.terraform.lock.hcl` records and why you commit it
- Tag every resource with `default_tags` and confirm it with `tags_all`
- Upgrade a provider deliberately and review the effect in a plan

## Prerequisites

- [TF-101: First apply](./tf-101-first-apply.md)
- Code: [`labs/terraform/tf-102-providers-versions`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/terraform/tf-102-providers-versions)

## Cost

About $0.00. One empty bucket with versioning on. Nothing bills by the hour.

## Steps

### 1. Start from TF-101 and split the files

Make a new directory. You'll move the `terraform` block into its own file, which is the convention because that file is the first place a reader looks.

```bash
mkdir tf-102 && cd tf-102
```

Create `versions.tf`. The constraints are the point of this lab, so read them closely.

```hcl
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.51.0"
    }
  }
}
```

`required_version = ">= 1.10"` is a floor. It stops anyone on an older Terraform from running the code, and it's the right shape because you want people to be able to upgrade Terraform without editing every repo.

`~> 6.51.0` is the pessimistic operator. It means `>= 6.51.0` and `< 6.52.0`: patch releases are allowed, a new minor isn't. Most teams use the looser `~> 6.51`, which allows any `6.x` from `6.51` up and blocks only the next major version, because majors are where providers make breaking changes. This lab uses the tight form to start so that you have something to upgrade later.

| Constraint | Allows |
| --- | --- |
| `= 6.51.0` | Exactly that version |
| `~> 6.51.0` | `6.51.0` up to, but not including, `6.52.0` |
| `~> 6.51` | `6.51` up to, but not including, `7.0` |
| `>= 6.0, < 7.0` | The same range written out |

Modules you publish for others to use should use the wide form (`>= 6.0, < 7.0`), because a narrow pin in a module can conflict with the caller's. Root modules, the ones you run `apply` in, use `~>`.

### 2. Write the provider with default_tags

Tags are how you find what a resource is, who owns it and what it costs. Setting them on every resource by hand means someone forgets. `default_tags` applies them to every taggable resource the provider creates.

Create `variables.tf`:

```hcl
variable "region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project name, used in resource names and the Project tag."
  type        = string
  default     = "labs-tf102"
}

variable "environment" {
  description = "Environment name, used in resource names and the Environment tag."
  type        = string
  default     = "dev"
}
```

Create `main.tf`:

```hcl
provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "tf-102"
      ManagedBy   = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "this" {
  bucket = "${var.project}-${var.environment}-${data.aws_caller_identity.current.account_id}-${var.region}"
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket = aws_s3_bucket.this.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id

  versioning_configuration {
    status = "Enabled"
  }
}
```

Create `outputs.tf`. The second output lets you see the tags Terraform will really apply.

```hcl
output "bucket_name" {
  description = "Name of the bucket."
  value       = aws_s3_bucket.this.id
}

output "bucket_tags_all" {
  description = "Every tag on the bucket, including the ones default_tags added."
  value       = aws_s3_bucket.this.tags_all
}
```

### 3. Initialize and read the lock file

```bash
terraform init
cat .terraform.lock.hcl
```

The lock file records the exact provider version `init` picked, plus checksums of the provider package. The lock file says `version = "6.51.0"` or a later `6.51.x` patch: the newest release that fits your constraint. From now on every `init` installs that exact version, whatever has been released since.

Check what you got:

```bash
terraform version
```

### 4. Commit the lock file

The lock file belongs in git. Without it, your laptop, your teammate's and your CI runner each resolve the constraint on the day they run `init`, and can end up on different versions. Commit it:

```bash
git add .terraform.lock.hcl versions.tf main.tf variables.tf outputs.tf
git status --short
```

Never commit the `.terraform` directory (the provider binaries) or `terraform.tfstate`. The repo's `.gitignore` already excludes both.

Lock files hold checksums per platform. If you develop on a Mac and CI runs on Linux, add the CI platform's checksums once so `init` doesn't fail there:

```bash
terraform providers lock -platform=linux_amd64 -platform=darwin_arm64 -platform=linux_arm64
```

Commit the updated file.

### 5. Apply and check the tags

```bash
terraform apply
terraform output bucket_tags_all
```

You should see all four default tags: `Project`, `Environment`, `Lab`, `ManagedBy`. In the plan, these appear under `tags_all` and not under `tags`, which is how you tell a default tag from one set on the resource itself. A tag set on a resource wins over a default tag with the same key.

### 6. Upgrade the provider on purpose

Change the constraint in `versions.tf` to the version you were meant to reach:

```hcl
      version = "~> 6.75"
```

Now try a plain `init`:

```bash
terraform init
```

It refuses, with an error that the locked provider version doesn't match the new constraint. That's the lock file doing its job. Upgrading is a separate, explicit step:

```bash
terraform init -upgrade
git diff .terraform.lock.hcl
```

The diff shows the old and new version and the new checksums. Then plan:

```bash
terraform plan
```

The goal is `No changes.` An upgrade within a major version that changes your plan is something to read carefully before applying. If the plan shows changes, look at the provider's changelog before you apply. In a team, the lock file diff and the plan go in the same pull request, so a reviewer sees both.

Commit the new lock file and constraint together.

## Verify

```bash
terraform version
terraform plan
aws s3api get-bucket-tagging --bucket "$(terraform output -raw bucket_name)"
```

`terraform version` should list the provider at the version the lock file records, `plan` should say `No changes`, and the bucket should carry all four tags.

## Cleanup

```bash
terraform destroy
```

Type `yes`. You should see `Destroy complete! Resources: 3 destroyed.`

## Going further

- Set `required_version = ">= 1.99"` and run `terraform init`. Read the error, then put it back.
- Write a constraint that would let `init -upgrade` move you to a 7.x provider. Why is `~>` the safer default?
- Add a tag directly on the bucket resource with the same key as a default tag, run a plan, and see which value wins.
