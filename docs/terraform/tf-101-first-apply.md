# TF-101: First apply

You create one private S3 bucket with Terraform, read the plan before you approve it, look at the state file it leaves behind, and destroy everything. It's the whole Terraform loop on the smallest resource that's worth having.

## Objectives

- Run `terraform init`, `plan`, `apply` and `destroy` and say what each does
- Read a plan and tell creates from changes from destroys
- Explain what the state file is and why you don't edit or commit it

## Prerequisites

- [Prerequisites](../getting-started/prerequisites.md), including a working `aws sts get-caller-identity`
- Code: [`labs/terraform/tf-101-first-apply`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/terraform/tf-101-first-apply)

## Cost

About $0.00. An empty S3 bucket costs nothing, and nothing in this lab bills by the hour. Destroy it at the end anyway.

## Steps

### 1. Check your tools and sign-in

Confirm Terraform is 1.10 or newer and that your AWS session is a role, not a user or root.

```bash
terraform version
aws sts get-caller-identity
```

The `Arn` should contain `assumed-role`. If your session has expired, sign in again the way you did in the prerequisites.

### 2. Create the working directory

Terraform reads every `.tf` file in the directory you run it from. Make an empty one.

```bash
mkdir tf-101 && cd tf-101
```

### 3. Write the configuration

Create `variables.tf`. A variable keeps the region out of the resource code.

```hcl
variable "region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "us-east-1"
}
```

Create `main.tf`. The `terraform` block says which Terraform and which provider you need. The `provider` block configures AWS and tags everything it creates. The two resources are the bucket and a block that makes it impossible to expose publicly.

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

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = "cloud-engineering-labs"
      Environment = "dev"
      Lab         = "tf-101"
    }
  }
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "first" {
  bucket = "labs-tf101-${data.aws_caller_identity.current.account_id}-${var.region}"
}

resource "aws_s3_bucket_public_access_block" "first" {
  bucket = aws_s3_bucket.first.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
```

Bucket names are unique across every AWS account, so the name includes your account ID. The `data` block looks that ID up instead of making you hardcode it. The second resource refers to `aws_s3_bucket.first.id`, and that reference is how Terraform knows to create the bucket first.

Create `outputs.tf`:

```hcl
output "bucket_name" {
  description = "Name of the bucket."
  value       = aws_s3_bucket.first.id
}

output "bucket_arn" {
  description = "ARN of the bucket."
  value       = aws_s3_bucket.first.arn
}
```

### 4. Initialize

`init` downloads the AWS provider into a hidden `.terraform` directory and writes `.terraform.lock.hcl`.

```bash
terraform init
```

Look for `Terraform has been successfully initialized!` and the line saying which version of `hashicorp/aws` was installed.

### 5. Format and validate

These two catch typos and style drift before you spend an API call.

```bash
terraform fmt
terraform validate
```

`fmt` rewrites your files and lists the ones it changed. `validate` should print `Success! The configuration is valid.`

### 6. Plan

A plan compares your code to what exists and prints the difference. It changes nothing.

```bash
terraform plan
```

Read it from the top. Each resource has a symbol in front of it:

| Symbol | Meaning |
| --- | --- |
| `+` | Will be created |
| `~` | Will be changed in place |
| `-` | Will be destroyed |
| `-/+` | Will be destroyed and recreated |

Yours should show two resources with `+`, a `data` source that reads at plan time, and a summary line shaped like `Plan: 2 to add, 0 to change, 0 to destroy.` Some values show `(known after apply)`. Those are values AWS assigns, so Terraform can't know them yet. The `tags_all` entry on each resource is where `default_tags` shows up.

Get in the habit of reading the summary line first. If you expected two additions and see a destroy, stop and find out why before going further.

### 7. Apply

```bash
terraform apply
```

Terraform prints the plan again and waits. Type `yes` only after you've read it. It finishes with `Apply complete! Resources: 2 added, 0 changed, 0 destroyed.` followed by your outputs.

### 8. Look at the state

Terraform now has a record of what it created. By default that's a file next to your code.

```bash
ls
terraform state list
terraform state show aws_s3_bucket.first
```

The file `terraform.tfstate` is how Terraform maps `aws_s3_bucket.first` in your code to a real bucket in AWS. Treat it as sensitive: it can hold secrets and resource attributes in plain text. Don't edit it by hand and don't commit it. The next labs move it somewhere safer. For now, notice that `.gitignore` in this repo already excludes `*.tfstate`.

### 9. Run plan again

```bash
terraform plan
```

You should see `No changes. Your infrastructure matches the configuration.` Running apply twice does nothing the second time. That property is what makes Terraform safe to run from a pipeline.

### 10. Make a change

Add a tag to the provider block in `main.tf`, under the existing tags:

```hcl
      Owner       = "platform-team"
```

Run `terraform plan`. Tags change in place, so the bucket shows `~` with the new tag under `tags_all`, and the summary reads `Plan: 0 to add, 1 to change, 0 to destroy.` The public access block isn't taggable, so it isn't listed. Apply it, then remove the tag and apply again to put things back.

## Verify

Ask AWS directly, not Terraform, whether the bucket exists and is private.

```bash
BUCKET=$(terraform output -raw bucket_name)
aws s3api head-bucket --bucket "$BUCKET"
aws s3api get-public-access-block --bucket "$BUCKET"
aws s3api get-bucket-tagging --bucket "$BUCKET"
```

`head-bucket` prints nothing on success. The public access block should show all four settings as `true`, and the tagging call should list `Project`, `Environment` and `Lab`.

## Cleanup

```bash
terraform destroy
```

Read the plan (`2 to destroy`), type `yes`, and wait for `Destroy complete! Resources: 2 destroyed.` Then confirm the bucket is gone:

```bash
aws s3api head-bucket --bucket "$BUCKET"
```

That should now fail with a `404` error. The local state file still exists but lists no resources.

## Going further

- Run `terraform plan -out=tfplan`, then `terraform apply tfplan`, and note why applying a saved plan is safer in a pipeline than applying a fresh one.
- Delete the bucket in the console, then run `terraform plan`. What does Terraform want to do, and why?
- Run `terraform show` and compare its output with `terraform state show`.
