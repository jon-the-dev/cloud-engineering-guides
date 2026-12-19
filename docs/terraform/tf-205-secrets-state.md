# TF-205: Secrets and state

You'll find out where a password ends up when Terraform creates it, then keep it out of state entirely with ephemeral values and write-only arguments, and lock down the bucket that holds state for everything else. The state file is the most sensitive artifact in an infrastructure repo, and most teams don't treat it that way until after something leaks.

## Objectives

- Show that Terraform state holds secrets in plaintext, and find them
- Say what `sensitive = true` protects (terminal output) and what it doesn't (state)
- Generate and store a secret without it ever reaching state, using an ephemeral resource and a write-only argument
- Read an existing secret at apply time without storing it
- Harden an S3 state bucket: encryption, versioning, TLS-only, a principal allowlist and per-environment access

## Prerequisites

- [Prerequisites](../getting-started/prerequisites.md)
- Labs TF-101 through TF-105 (including TF-104, remote state) and TF-201
- Terraform 1.11 or newer. Write-only arguments need it, and the other labs only need 1.10. Check with `terraform version`.
- Code: [`labs/terraform/tf-205-secrets-state`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/terraform/tf-205-secrets-state). `insecure/` is the anti-pattern, kept so you can run it. `state-bucket/` is the hardened bucket.

## Cost

Standard SSM parameters are free, including `SecureString` ones that use the AWS managed key. The state bucket costs pennies for the tiny files it holds. Nothing in this lab uses Secrets Manager (about $0.40 per secret per month) or a customer managed KMS key ($1 per month), though the page tells you where they'd fit.

## Steps

### 1. See what's in state

Start with the mistake everyone makes first. Create `~/tf-205/insecure/main.tf`:

```hcl
# Do not copy this. It is here so you can see what ends up in state when you do it the old way.
provider "aws" {
  region = "us-east-1"
}

resource "random_password" "db" {
  length  = 32
  special = false
}

resource "aws_ssm_parameter" "db_password" {
  name  = "/tf205-insecure/dev/db-password"
  type  = "SecureString"
  value = random_password.db.result
}

output "db_password" {
  value     = random_password.db.result
  sensitive = true
}
```

Add the version pins in `versions.tf`:

```hcl
terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.9"
    }
  }
}
```

```bash
cd ~/tf-205/insecure
terraform init
terraform apply
```

Terraform generates a password and stores it as an encrypted `SecureString` parameter. The password is protected in AWS. Now look at what Terraform kept.

```bash
terraform output db_password
```

You get `<sensitive>`, which is what `sensitive = true` promises. Then:

```bash
terraform output -raw db_password
terraform state pull | jq -r '.resources[] | select(.type == "random_password") | .instances[0].attributes.result'
```

Both print the password. The second reads the raw state file, and there's nothing in it to decrypt. Anyone who can read the state, which includes everyone with access to the bucket, every CI job that runs a plan and every laptop with a local copy, can read the password. The same goes for the SSM parameter's `value` attribute and anything else Terraform has a copy of.

### 2. What `sensitive` does and doesn't do

`sensitive = true` on a variable or output tells Terraform to hide the value in plan and apply output and in `terraform output` without `-raw` or `-json`. It spreads: a value computed from a sensitive one is sensitive too. That's useful, because it keeps secrets out of CI logs and screen shares.

It doesn't encrypt anything. It doesn't remove the value from state. It doesn't stop `terraform output -raw`, `terraform show -json` or a direct read of the state file. Treat it as a seatbelt for the terminal, not as a security boundary. If the secret is in state, the state is the secret.

Destroy the insecure example before you move on:

```bash
terraform destroy
```

### 3. Keep the secret out of state

Terraform 1.10 added ephemeral resources, whose values exist only while a plan or apply is running and are never written to the plan file or state. Terraform 1.11 added write-only arguments, which are resource arguments that Terraform sends to the provider and then forgets. Put the two together and a secret can go from generator to AWS without Terraform ever keeping a copy. The AWS provider supports this on `aws_ssm_parameter` (the `value_wo` argument) and on `aws_secretsmanager_secret_version` (`secret_string_wo`).

Create `~/tf-205/versions.tf` with the same content as above, then the inputs:

```hcl
# variables.tf
variable "project" {
  description = "Project name, used in parameter paths and the Project tag."
  type        = string
  default     = "tf205"
}

variable "environment" {
  description = "Deployment environment."
  type        = string
  default     = "dev"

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

variable "db_password_version" {
  description = "Bump this number to generate and store a new password."
  type        = number
  default     = 1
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

# Ephemeral: generated for this run only, never written to the plan or the state.
ephemeral "random_password" "db" {
  length  = 32
  special = false
}

# value_wo is write-only: Terraform sends it to AWS and stores nothing. Terraform cannot
# see the value later, so it only re-sends it when value_wo_version changes.
resource "aws_ssm_parameter" "db_password" {
  name             = "/${var.project}/${var.environment}/db-password"
  description      = "Database password, generated by Terraform and never stored in its state."
  type             = "SecureString"
  value_wo         = ephemeral.random_password.db.result
  value_wo_version = var.db_password_version
}
```

```hcl
# outputs.tf
output "db_password_parameter" {
  description = "Where applications read the password from. This is a name, not the secret."
  value       = aws_ssm_parameter.db_password.name
}
```

Compare this with the insecure version. The resource is `ephemeral "random_password"` and not `resource "random_password"`. The parameter takes `value_wo` and not `value`. There's no output carrying the password, because an ephemeral value can't be put in a normal output. Terraform enforces that: if you try to use an ephemeral value somewhere that would store it, such as a regular `value` argument, the plan fails with an error saying so. The rule protects you from yourself.

```bash
cd ~/tf-205
terraform init
terraform apply
```

The plan should show the parameter being created with `value_wo` marked sensitive, and `Plan: 1 to add, 0 to change, 0 to destroy.` Now check both halves of the claim. The state has no password:

```bash
terraform state pull | jq '.resources[] | {type, name}'
terraform state pull | grep -c "$(aws ssm get-parameter --name /tf205/dev/db-password --with-decryption --query Parameter.Value --output text)"
```

The first lists the `aws_ssm_parameter` and nothing for `random_password`, because an ephemeral resource isn't state. The second command fetches the real password from SSM and counts how many times it appears in state. It should print `0`. And the secret is where applications need it:

```bash
aws ssm get-parameter --name /tf205/dev/db-password --query Parameter.Type --output text
```

That prints `SecureString`. Reading its value takes the `--with-decryption` flag and IAM permission to decrypt, which is where access control belongs.

### 4. Rotate the secret

Terraform can't see a write-only value after it sends it, so it can't tell whether the parameter changed. You tell it to send a new one by changing the companion version number. Run:

```bash
terraform apply -var db_password_version=2
```

The plan should show one in-place update, `value_wo_version` from `1` to `2`, and the apply writes a freshly generated password. Add `db_password_version = 2` to a `terraform.tfvars` file from now on, or the next plan shows an update back to `1`. The trade-off is real: because Terraform stores nothing, it also can't detect that someone overwrote the parameter in the console. Drift on a write-only value is invisible, and the version bump is the only trigger.

### 5. Read an existing secret without storing it

Often the secret already exists, such as an API token a person put in Parameter Store, and Terraform needs it to configure something. The old way was a data source, which writes the value to state:

```hcl
data "aws_ssm_parameter" "token" {
  name = "/ci/github-token"
}
```

Now use the ephemeral version, which fetches the value for this run and drops it. An ephemeral value can be used in a provider block, in another write-only argument, in provisioner and connection settings, and in other ephemeral values:

```hcl
ephemeral "aws_ssm_parameter" "github_token" {
  arn = "arn:aws:ssm:us-east-1:123456789012:parameter/ci/github-token"
}

provider "github" {
  token = ephemeral.aws_ssm_parameter.github_token.value
}
```

(The `github` provider would need its own entry in `required_providers`. The snippet shows the shape, and the same wiring works for any provider that takes a token.) That's the pattern: a provider that needs a credential gets it from a secret store at apply time, and the credential is never in your code, your tfvars or your state. `aws_secretsmanager_secret_version` has the same ephemeral form with a `secret_string` attribute.

Two habits cover most of the rest. Never put a secret in a `.tfvars` file, or any file you commit. If a variable must carry a secret, mark it `sensitive`, pass it as an environment variable (`TF_VAR_name`) and keep it out of shell history. And when a resource only offers a plain argument for a secret, with no `_wo` form, assume it ends up in state and protect the state accordingly. That's the next step.

### 6. Lock down the state bucket

Some secrets will still be in state, so the bucket needs the care you'd give a secrets store. The `state-bucket` directory in the lab builds one. Read it piece by piece. Create `~/tf-205/state-bucket/` with a `versions.tf` that needs only the AWS provider:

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

Then `variables.tf`:

```hcl
variable "bucket_name" {
  description = "Globally unique name for the state bucket, for example mycompany-tfstate-dev-123456789012-us-east-1."
  type        = string
}

variable "region" {
  description = "AWS region for the bucket."
  type        = string
  default     = "us-east-1"
}

variable "allowed_principal_arns" {
  description = "Role ARNs (wildcards allowed) that may use the bucket. Everyone else is denied, including administrators. Empty list turns the allowlist off."
  type        = list(string)
  default     = []
}

variable "noncurrent_version_days" {
  description = "Days to keep old state versions before they expire."
  type        = number
  default     = 90
}
```

The bucket itself, and its protections, go in `main.tf`:

```hcl
provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = "tf205"
      Environment = "core"
      ManagedBy   = "terraform"
    }
  }
}

resource "aws_s3_bucket" "state" {
  bucket = var.bucket_name

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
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
    bucket_key_enabled = true

    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket     = aws_s3_bucket.state.id
  depends_on = [aws_s3_bucket_versioning.state]

  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}
```

Each block earns its place. `prevent_destroy` makes Terraform refuse to delete the bucket, since destroying it would destroy the record of everything you've built. Ownership controls turn off object ACLs, so access is decided by policy alone. The public access block makes a public bucket impossible, whatever anyone does to the policy later. Versioning is your undo: a bad apply or a corrupted write leaves the previous state recoverable, and it's the reason to never turn it off. Default encryption means nothing sits on disk in the clear. The lifecycle rule stops old versions from piling up forever. Keeping 90 days of history is enough to recover from a mistake without storing every state file you ever wrote.

Encryption here is SSE-S3. A customer managed KMS key adds an audit trail and lets you revoke access by disabling the key, at about $1 per month per key plus request charges. Add it when you hold regulated data or must prove who decrypted what. Scanners like trivy flag its absence (AVD-AWS-0132, which TF-203 covers), and for a small account the cost-first choice is to accept that finding with a written reason.

Now the policy, which has two rules:

```hcl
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

  dynamic "statement" {
    for_each = length(var.allowed_principal_arns) > 0 ? [1] : []

    content {
      sid       = "DenyEveryoneExceptAllowedRoles"
      effect    = "Deny"
      actions   = ["s3:*"]
      resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]

      principals {
        type        = "*"
        identifiers = ["*"]
      }

      condition {
        test     = "ArnNotLike"
        variable = "aws:PrincipalArn"
        values   = var.allowed_principal_arns
      }
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket     = aws_s3_bucket.state.id
  policy     = data.aws_iam_policy_document.state.json
  depends_on = [aws_s3_bucket_public_access_block.state]
}
```

```hcl
# outputs.tf
output "bucket_name" {
  description = "Name of the state bucket, for the backend block."
  value       = aws_s3_bucket.state.id
}
```

The first statement refuses any request that isn't over TLS. The second is an allowlist. It denies every principal that doesn't match one of your roles, including the account's administrators. Because an explicit deny beats any allow, even an admin with `s3:*` is stopped, which is the point: reading state becomes something only your pipeline role and a break-glass role can do. The danger is locking yourself out. A wrong ARN pattern denies everyone, and the only way back is the account's root user removing the policy. So apply with the list empty first, confirm the roles' ARNs from `aws sts get-caller-identity`, then add them. SSO roles look like `arn:aws:iam::123456789012:role/aws-reserved/sso.amazonaws.com/*/AWSReservedSSO_Admin_*` and GitHub OIDC roles look like `arn:aws:iam::123456789012:role/github-*`. Use wildcards where the role name has a generated suffix.

Create a `terraform.tfvars`, with your own bucket name and the allowlist left empty:

```hcl
bucket_name            = "yourcompany-tf205-state-123456789012-us-east-1"
allowed_principal_arns = []
```

```bash
cd ~/tf-205/state-bucket
terraform init
terraform apply
```

### 7. Give each environment its own slice

The allowlist keeps strangers out. It doesn't stop the dev pipeline reading prod's state, and prod's state can hold prod's secrets. Because TF-201 gives each environment its own key prefix, you can scope each role's IAM permissions to its prefix. A role for the dev pipeline gets this policy and no more:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Effect": "Allow",
      "Action": "s3:ListBucket",
      "Resource": "arn:aws:s3:::yourcompany-tf205-state-123456789012-us-east-1",
      "Condition": { "StringLike": { "s3:prefix": ["tf-201/dev/*"] } }
    },
    {
      "Effect": "Allow",
      "Action": ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"],
      "Resource": "arn:aws:s3:::yourcompany-tf205-state-123456789012-us-east-1/tf-201/dev/*"
    }
  ]
}
```

`DeleteObject` is there because `use_lockfile = true` writes a `.tflock` object next to the state and deletes it when the run ends. Without it, locking fails. The prod role gets the same policy with `tf-201/prod/*`. A compromised dev pipeline can now read dev's state and nothing else, which is the same blast radius argument TF-201 made for the directories, applied to the bucket. If you split environments into accounts, as TF-201 describes, you can go further and give each account its own state bucket.

## Verify

Check the state bucket's protections from the CLI:

```bash
BUCKET="$(terraform output -raw bucket_name)"
aws s3api get-bucket-versioning --bucket "${BUCKET}" --query Status --output text
aws s3api get-public-access-block --bucket "${BUCKET}" --query PublicAccessBlockConfiguration
aws s3api get-bucket-encryption --bucket "${BUCKET}" --query 'ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm' --output text
aws s3api get-bucket-policy --bucket "${BUCKET}" --query Policy --output text | jq '.Statement[].Sid'
```

You should see `Enabled`, all four public access settings `true`, `AES256`, and the `DenyInsecureTransport` statement (plus the allowlist one if you set it). And confirm for the secret from step 3 that the count of the password in state was `0`.

## Cleanup

Destroy the secrets example first:

```bash
cd ~/tf-205
terraform destroy
```

For the state bucket, remove the `lifecycle { prevent_destroy = true }` block from `aws_s3_bucket.state`, then:

```bash
cd ~/tf-205/state-bucket
terraform destroy
```

This works because the bucket is empty. If you stored real state in it, empty it first, including old versions, or you'll be stuck with a bucket that can't be deleted. The insecure example was destroyed in step 2.

## Going further

- Add `aws_secretsmanager_secret_version` with `secret_string_wo` and compare how the two stores handle rotation. Note the per-secret monthly cost.
- Mark a module variable `ephemeral = true` and pass the ephemeral password through a module to a write-only argument.
- Turn on S3 server access logging for the state bucket and write an Athena query that lists who read prod's state last week.
- Run `trivy config` and `checkov` on the `state-bucket` directory and decide, with a written reason, what to fix and what to suppress.
