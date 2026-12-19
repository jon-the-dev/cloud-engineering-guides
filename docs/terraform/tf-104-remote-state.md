# TF-104: Remote state

State on your laptop works until a second person, or a pipeline, needs to run the same code. You create an S3 bucket to hold state, move your website's state into it, and see how Terraform locks it so two runs can't collide. You also solve the awkward question of who creates the state bucket in the first place.

## Objectives

- Create a state bucket with versioning, encryption and a public access block
- Configure `backend "s3"` with `use_lockfile = true` and migrate existing local state into it
- Show what a state lock looks like and what happens when two runs collide
- Explain the bootstrap problem and two ways to handle it

## Prerequisites

- [TF-103: Variables, outputs and locals](./tf-103-variables-outputs.md)
- Code: [`labs/terraform/tf-104-remote-state`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/terraform/tf-104-remote-state)

## Cost

About $0.00. The state bucket holds a few kilobytes. The website from TF-103 is back in this lab, with the same free-tier cost and the same slow CloudFront create and delete (several minutes each way). If you still have TF-103 deployed, destroy it first.

## Why remote state

Local state has three problems. It lives on one machine, so nobody else can run the code. It's unprotected, so one deleted file leaves Terraform with no memory of what it built. And nothing stops two people applying at once and corrupting each other's work.

An S3 backend fixes all three. The bucket is shared, versioned so you can recover an earlier state, and encrypted. Terraform 1.10 added native locking: with `use_lockfile = true` it writes a small `.tflock` object next to the state file, using S3 conditional writes so only one writer succeeds. Older guides tell you to create a DynamoDB table for locks. You don't need one.

## Steps

### 1. Write the bootstrap configuration

The state bucket has to exist before any configuration can store state in it. So it gets its own tiny configuration, applied first with local state. Make a working directory with two subdirectories:

```bash
mkdir -p tf-104/bootstrap tf-104/static-site && cd tf-104/bootstrap
```

Create `variables.tf`:

```hcl
variable "region" {
  description = "AWS region for the state bucket."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Prefix for the bucket name and the Project tag."
  type        = string
  default     = "labs-tf104"
}
```

Create `main.tf`:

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
      Project     = var.project
      Environment = "shared"
      Lab         = "tf-104"
      ManagedBy   = "terraform"
    }
  }
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "state" {
  bucket = "${var.project}-tfstate-${data.aws_caller_identity.current.account_id}-${var.region}"

  # Lab only: lets `terraform destroy` empty the bucket. Remove this in a real account.
  force_destroy = true
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

data "aws_iam_policy_document" "state" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state.json

  depends_on = [aws_s3_bucket_public_access_block.state]
}
```

Versioning is what lets you roll back a bad state write. Encryption uses the S3-managed key (`AES256`), which is free. A KMS key adds a monthly charge and per-request fees, and buys you key-level access control you don't need in a lab. The policy refuses any request that isn't over TLS.

Create `outputs.tf`:

```hcl
output "bucket_name" {
  description = "Name of the state bucket. Feed this to the backend configuration."
  value       = aws_s3_bucket.state.id
}

output "region" {
  description = "Region the state bucket lives in."
  value       = var.region
}
```

### 2. Apply the bootstrap

```bash
terraform init
terraform apply
```

Expect `Plan: 5 to add`. This configuration keeps its state locally in `terraform.tfstate`. That's the bootstrap problem in one sentence: the thing that stores state can't store its own state until it exists.

### 3. Decide what to do with the bootstrap state

You have three honest options:

1. Keep the bootstrap state local and small. It manages one bucket, it changes almost never, and you can rebuild it. Keep the file somewhere backed up, or accept that if you lose it you'll `terraform import` the bucket.
2. Make it self-hosting. After the bucket exists, add a `backend "s3"` block to the bootstrap itself and run `terraform init -migrate-state`. Its state then lives in the bucket it created. The cost is that destroying the bucket needs the reverse dance.
3. Create the bucket by hand once, with the AWS CLI, and keep Terraform out of it.

This lab uses option 1 and explains option 2 at the end. Whichever you pick, write it down in the repo so the next person doesn't wonder where the state bucket came from.

Note the bucket name for the next step:

```bash
terraform output bucket_name
```

### 4. Write the website configuration with a backend

Move to `../static-site`. Copy `website/` and the five files from TF-103 (`variables.tf`, `locals.tf`, `main.tf`, `outputs.tf`, `terraform.tfvars`), changing only the `project` default to `labs-tf104` and the `Lab` tag to `tf-104`.

```bash
cd ../static-site
cp -r ../../tf-103/website .
cp ../../tf-103/{variables.tf,locals.tf,main.tf,outputs.tf,terraform.tfvars} .
```

Adjust the paths to wherever your TF-103 directory is. Then edit `variables.tf`, `main.tf` and `terraform.tfvars` so `project` is `labs-tf104` and `Lab` is `tf-104`.

Create `versions.tf` with a backend block:

```hcl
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
```

Backend blocks can't use variables or references. That's a Terraform limitation, and it's why the bucket name lives in a separate file passed at init time. Create `backend.hcl` with the values from the bootstrap output (this file isn't a secret, but it's specific to your account, so don't commit it):

```hcl
bucket = "labs-tf104-tfstate-123456789012-us-east-1"
region = "us-east-1"
```

Use your real bucket name.

### 5. Apply with local state first

To see a migration, you need existing local state. Temporarily comment out the whole `backend "s3"` block in `versions.tf` (leave a note to yourself), then:

```bash
terraform init
terraform apply
```

This is the slow one: CloudFront takes several minutes. When it finishes, `ls` shows a `terraform.tfstate` file holding the distribution and everything else.

### 6. Migrate the state

Uncomment the backend block, then re-run init with the backend config:

```bash
terraform init -migrate-state -backend-config=backend.hcl
```

Terraform notices the backend changed and asks whether to copy the existing state. Answer `yes`. It should end with `Successfully configured the backend "s3"!`.

Check that it worked, and that nothing changed:

```bash
aws s3 ls "s3://<your-state-bucket>/tf-104/static-site/"
terraform plan
```

The listing should show `terraform.tfstate`. The plan should say `No changes.` Your infrastructure didn't move, only Terraform's memory of it. Now delete the local copy so there's one source of truth:

```bash
rm -f terraform.tfstate terraform.tfstate.backup
```

Terraform may leave a `.backup` file next to the local state. Only remove these after the plan above came back clean.

From now on, a teammate who clones the repo runs `terraform init -backend-config=backend.hcl` and sees the same state you do.

### 7. Watch a lock

Open two terminals in `tf-104/static-site`. In the first, start an apply and don't answer the prompt:

```bash
terraform apply
```

Terraform has read the state and taken the lock by now, and waits at `Enter a value:`. In the second terminal:

```bash
terraform plan -lock-timeout=5s
```

It waits five seconds, then fails. Look for `Error: Error acquiring the state lock` and a block of lock info listing a lock `ID`, the `Who` (your user and host), the `Operation` (`OperationTypeApply`), and `Created`. That output tells the second person exactly who to ask.

While the first terminal is still waiting, look at the bucket from a third shell:

```bash
aws s3 ls "s3://<your-state-bucket>/tf-104/static-site/"
```

You should see a `terraform.tfstate.tflock` object next to the state. Go back to the first terminal and answer `no`. The lock object disappears, and `aws s3 ls` shows only the state again.

If a run is killed and leaves a lock behind, `terraform force-unlock <ID>` clears it. Check that nobody is really running first. Forcing a lock while someone is mid-apply is how state gets corrupted.

### 8. Recover an earlier state

Versioning is your undo. List the versions of the state object:

```bash
aws s3api list-object-versions \
  --bucket "<your-state-bucket>" \
  --prefix "tf-104/static-site/terraform.tfstate" \
  --query 'Versions[].{Id:VersionId,Modified:LastModified}'
```

Each apply writes a new version. You'd restore one by copying an old version back over the current object. Don't do it now. Know that you can.

## Verify

```bash
terraform state list
terraform plan
aws s3api get-bucket-versioning --bucket "<your-state-bucket>"
aws s3api get-bucket-encryption --bucket "<your-state-bucket>"
```

`state list` should show your resources even though no local state file exists. `plan` should say `No changes.` Versioning should report `"Status": "Enabled"` and encryption should show `AES256`.

## Cleanup

Destroy the website first, since its state lives in the bucket. Then destroy the bootstrap.

```bash
cd tf-104/static-site
terraform destroy
cd ../bootstrap
terraform destroy
```

The first takes several minutes for CloudFront. The second removes the state bucket and every state version in it (`force_destroy` is what allows that). Once the state bucket is gone, any configuration still pointing at it will fail to init, so destroy in this order.

## Going further

- Make the bootstrap self-hosting: add a `backend "s3"` block to it with a different key, run `terraform init -migrate-state`, and note what you'd have to do to destroy it.
- Add a lifecycle rule to the state bucket that expires noncurrent versions after 90 days.
- Work out which IAM actions a pipeline role needs on the state bucket (`s3:GetObject`, `s3:PutObject`, `s3:DeleteObject` on the key, and `s3:ListBucket` on the bucket), and why the lock file needs `PutObject` and `DeleteObject`.
