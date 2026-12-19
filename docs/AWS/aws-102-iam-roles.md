# AWS-102: IAM roles and least privilege

You write an IAM role and a narrow policy in Terraform, assume the role from the CLI, hit an access-denied error, and fix it by reading what the error tells you. Then you check the policy with IAM Access Analyzer and the policy simulator instead of by trial and error.

## Objectives

- Explain the difference between a role's trust policy and its permission policy
- Write both in Terraform with `aws_iam_policy_document`
- Assume a role from the CLI with a profile that chains from your SSO sign-in
- Read an access-denied error and turn it into the smallest policy change that fixes it
- Validate a policy with Access Analyzer and the policy simulator

## Prerequisites

- [AWS-101: Account setup and guardrails](./aws-101-account-guardrails.md), so you're signed in through IAM Identity Center
- Terraform fundamentals (tf-1xx), and `TF_STATE_BUCKET` set as described in [Before you start](../AWS.md#before-you-start)
- Code: [`labs/aws/aws-102-iam-roles`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/aws/aws-102-iam-roles)

## Cost

About $0.00. IAM, STS and Access Analyzer policy validation are free. The S3 bucket holds one tiny object. Nothing bills by the hour.

## Why roles and not IAM users

An IAM user with an access key has a password-equivalent that never expires. It ends up in a `.env` file, a CI secret, a laptop backup, and eventually a public repo. A role has no credentials of its own: whoever assumes it gets keys that expire in an hour or so. People reach roles through IAM Identity Center (AWS-101), machines reach them through their service (EC2 instance profiles, Lambda execution roles), and CI reaches them through OIDC federation (the cicd-1xx labs). None of those paths needs an IAM user, so no lab in this repo creates one.

A role has two policies, and mixing them up is the most common IAM mistake:

1. The trust policy says who may assume the role.
2. The permission policy says what the role may do once assumed.

## Steps

### 1. Set up the directory

```bash
mkdir aws-102-iam-roles && cd aws-102-iam-roles
```

Create `versions.tf`:

```hcl
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  backend "s3" {
    key          = "aws-labs/aws-102/terraform.tfstate"
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "aws-102"
    }
  }
}
```

Create `variables.tf`:

```hcl
variable "region" {
  description = "Region to create the bucket in."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Value of the Project tag and the prefix for resource names."
  type        = string
  default     = "aws-labs"
}

variable "environment" {
  description = "Value of the Environment tag."
  type        = string
  default     = "lab"
}
```

### 2. Write the role with a read-only policy

The role is for a job that reads reports from one prefix in one bucket. Start by giving it only list and read. Create `main.tf`:

```hcl
data "aws_caller_identity" "current" {}

data "aws_iam_session_context" "current" {
  arn = data.aws_caller_identity.current.arn
}

resource "aws_s3_bucket" "data" {
  bucket        = "${var.project}-aws-102-${data.aws_caller_identity.current.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket = aws_s3_bucket.data.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "hello" {
  bucket  = aws_s3_bucket.data.id
  key     = "reports/hello.txt"
  content = "hello from aws-102\n"
}

data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:PrincipalArn"
      values   = [data.aws_iam_session_context.current.issuer_arn]
    }
  }
}

resource "aws_iam_role" "reports" {
  name                 = "${var.project}-reports"
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "reports" {
  statement {
    sid       = "ListReportsPrefix"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.data.arn]

    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["reports/*"]
    }
  }

  statement {
    sid       = "ReadReports"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.data.arn}/reports/*"]
  }
}

resource "aws_iam_role_policy" "reports" {
  name   = "reports-access"
  role   = aws_iam_role.reports.id
  policy = data.aws_iam_policy_document.reports.json
}
```

Read the trust policy closely. The principal is your account, which on its own would let any role or user in the account with `sts:AssumeRole` permission use this role. The `aws:PrincipalArn` condition narrows it to one principal: the SSO role you signed in with. `aws_iam_session_context` turns your current session ARN (`arn:aws:sts::...:assumed-role/...`) into the underlying role ARN, which is what `aws:PrincipalArn` compares against.

Now the permission policy. `s3:ListBucket` is a bucket-level action, so its resource is the bucket ARN, and the `s3:prefix` condition limits listing to `reports/`. `s3:GetObject` is an object-level action, so its resource is an object ARN pattern. Getting bucket-level and object-level resources mixed up is the classic S3 policy bug.

Create `outputs.tf`:

```hcl
output "bucket" {
  description = "Bucket the role can read and write under reports/."
  value       = aws_s3_bucket.data.id
}

output "role_arn" {
  description = "ARN of the role to assume."
  value       = aws_iam_role.reports.arn
}

output "trusted_principal" {
  description = "The only principal allowed to assume the role."
  value       = data.aws_iam_session_context.current.issuer_arn
}

output "policy_json" {
  description = "The role's permission policy, for Access Analyzer."
  value       = data.aws_iam_policy_document.reports.json
}
```

Apply:

```bash
terraform init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="region=us-east-1"
terraform apply
```

### 3. Assume the role

Add a profile to `~/.aws/config` that assumes the new role using your SSO profile as the source. Replace the ARN with the `role_arn` output:

```ini
[profile lab-reports]
role_arn = arn:aws:iam::111122223333:role/aws-labs-reports
source_profile = labs
role_session_name = aws-102
```

The CLI signs in with `labs`, calls `sts:AssumeRole`, and caches the temporary keys. Check who you are now:

```bash
aws sts get-caller-identity --profile lab-reports
```

The `Arn` ends in `assumed-role/aws-labs-reports/aws-102`.

### 4. Read, then get denied

Reading works:

```bash
BUCKET=$(terraform output -raw bucket)

aws s3 ls "s3://${BUCKET}/reports/" --profile lab-reports
aws s3 cp "s3://${BUCKET}/reports/hello.txt" - --profile lab-reports
```

Writing doesn't:

```bash
echo "monthly numbers" > report.txt
aws s3 cp report.txt "s3://${BUCKET}/reports/report.txt" --profile lab-reports
```

The error has this shape:

```text
upload failed: ./report.txt to s3://aws-labs-aws-102-111122223333/reports/report.txt
An error occurred (AccessDenied) when calling the PutObject operation:
User: arn:aws:sts::111122223333:assumed-role/aws-labs-reports/aws-102 is not authorized to
perform: s3:PutObject on resource: "arn:aws:s3:::aws-labs-aws-102-111122223333/reports/report.txt"
because no identity-based policy allows the s3:PutObject action
```

Read it in pieces. It names the principal (the role session, so you know which policy to look at), the action (`s3:PutObject`), the exact resource ARN, and the reason. "No identity-based policy allows" means an implicit deny: nothing granted it. If it said "with an explicit deny", you'd go looking for a `Deny` statement in an SCP, a bucket policy or a permissions boundary instead, and adding an allow wouldn't help. Some services still return a terser message; when they do, the CloudTrail event for the failed call (AWS-101) carries the same action and resource.

Also try listing outside the prefix. It fails because of the `s3:prefix` condition:

```bash
aws s3 ls "s3://${BUCKET}/" --profile lab-reports
```

### 5. Fix it with the smallest change

The error told you the action and the resource, so grant exactly that pair and nothing more: `s3:PutObject` on `reports/*`. Not `s3:*`, and not the whole bucket. Add this statement to `data.aws_iam_policy_document.reports` in `main.tf`:

```hcl
  statement {
    sid       = "WriteReports"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.data.arn}/reports/*"]
  }
```

Apply and retry the upload:

```bash
terraform apply
aws s3 cp report.txt "s3://${BUCKET}/reports/report.txt" --profile lab-reports
```

IAM changes take a few seconds to propagate. If the first retry still fails, wait ten seconds and try again.

Your finished `main.tf` matches this:

```hcl
data "aws_caller_identity" "current" {}

data "aws_iam_session_context" "current" {
  arn = data.aws_caller_identity.current.arn
}

resource "aws_s3_bucket" "data" {
  bucket        = "${var.project}-aws-102-${data.aws_caller_identity.current.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "data" {
  bucket = aws_s3_bucket.data.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_object" "hello" {
  bucket  = aws_s3_bucket.data.id
  key     = "reports/hello.txt"
  content = "hello from aws-102\n"
}

data "aws_iam_policy_document" "trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${data.aws_caller_identity.current.account_id}:root"]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:PrincipalArn"
      values   = [data.aws_iam_session_context.current.issuer_arn]
    }
  }
}

resource "aws_iam_role" "reports" {
  name                 = "${var.project}-reports"
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  max_session_duration = 3600
}

data "aws_iam_policy_document" "reports" {
  statement {
    sid       = "ListReportsPrefix"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.data.arn]

    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["reports/*"]
    }
  }

  statement {
    sid       = "ReadReports"
    actions   = ["s3:GetObject"]
    resources = ["${aws_s3_bucket.data.arn}/reports/*"]
  }

  statement {
    sid       = "WriteReports"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.data.arn}/reports/*"]
  }
}

resource "aws_iam_role_policy" "reports" {
  name   = "reports-access"
  role   = aws_iam_role.reports.id
  policy = data.aws_iam_policy_document.reports.json
}
```

### 6. Validate instead of guessing

`terraform validate` checks HCL, not IAM. A policy can be valid Terraform and still be wrong or dangerously broad. Access Analyzer checks the policy grammar and flags security and style problems:

```bash
terraform output -raw policy_json > policy.json

aws accessanalyzer validate-policy \
  --policy-type IDENTITY_POLICY \
  --policy-document file://policy.json \
  --query 'findings[].[findingType,issueCode]'
```

An empty list means no findings. To see what a finding looks like, change `"s3:PutObject"` in `policy.json` to the misspelled `"s3:PutObjects"` and run it again. You get an `ERROR` finding with the issue code `INVALID_ACTION`, something Terraform would have applied without complaint and IAM would have silently never matched. (Edit only the local JSON, not the Terraform.)

The policy simulator answers "would this call be allowed?" without making the call:

```bash
aws iam simulate-principal-policy \
  --policy-source-arn "$(terraform output -raw role_arn)" \
  --action-names s3:GetObject s3:PutObject s3:DeleteObject \
  --resource-arns "arn:aws:s3:::${BUCKET}/reports/report.txt" \
  --query 'EvaluationResults[].[EvalActionName,EvalDecision]' \
  --output table
```

Expect `allowed` for `s3:GetObject` and `s3:PutObject`, and `implicitDeny` for `s3:DeleteObject`. The simulator is handy in code review: you can prove a policy change grants what the ticket asked for and nothing else.

## Verify

```bash
aws s3 ls "s3://${BUCKET}/reports/" --profile lab-reports
```

Both `hello.txt` and `report.txt` are listed. And this still fails with AccessDenied, because the role was never given delete:

```bash
aws s3 rm "s3://${BUCKET}/reports/report.txt" --profile lab-reports
```

## Cleanup

```bash
terraform destroy
rm -f report.txt policy.json
```

Remove the `[profile lab-reports]` section from `~/.aws/config`.

## Going further

- Add a permissions boundary to the role that denies `s3:DeleteObject` everywhere, then add delete to the role policy and watch the boundary win.
- Create an Access Analyzer external access analyzer for the account (it's free) and see what it reports about the buckets you've made.
- Generate a policy from CloudTrail activity with Access Analyzer's policy generation and compare it with the one you wrote.
