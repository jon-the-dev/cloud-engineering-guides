# AWS-101: Account setup and guardrails

You lock down the root user, sign in through IAM Identity Center instead of an IAM user, and put two guardrails in Terraform: a budget that emails you before spend gets out of hand, and a CloudTrail trail that records every API call in the account. Every later lab assumes this is in place.

## Objectives

- Protect the root user with MFA and stop using it
- Turn on IAM Identity Center, create a user and a permission set, and assign them to your account
- Sign in from the CLI with `aws configure sso` and short-lived credentials
- Create a cost budget and a multi-region CloudTrail trail with Terraform
- Explain why real setups use one AWS account per environment

## Prerequisites

- [Prerequisites](../getting-started/prerequisites.md)
- Steps 1 to 4 need only a browser and the AWS CLI. Step 5 onward uses Terraform with an S3 state bucket, which the Terraform fundamentals labs (tf-1xx) walk you through. Do those first if you haven't.
- Code: [`labs/aws/aws-101-account-guardrails`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/aws/aws-101-account-guardrails)

## Cost

About $0.00. IAM Identity Center, AWS Organizations and budgets with email alerts are free. The first trail that records management events in each Region is free; you pay a few cents a month for the log files in S3, and the bucket deletes them after 90 days. Nothing here bills by the hour.

## Steps

### 1. Put MFA on the root user

The root user can do anything, including close the account, and no policy can restrict it. Give it a second factor, then keep it in a drawer.

1. Sign in at <https://console.aws.amazon.com/> as the root user (the email address you signed up with).
2. Open the account menu in the top right and choose **Security credentials**.
3. Under **Multi-factor authentication (MFA)**, choose **Assign MFA device**. A passkey or hardware security key is the strongest option; an authenticator app is fine.
4. On the same page, look under **Access keys**. If any exist for root, delete them. Root should never have access keys.

AWS now requires MFA on root for most accounts, so you may already have one. Check anyway.

### 2. Turn on IAM Identity Center

IAM Identity Center gives people a single sign-in that hands out temporary credentials for a role in an account. Nothing long-lived ever sits on your laptop, and there's no IAM user to leak.

1. Still signed in as root, pick the Region you'll use for the labs (us-east-1) in the Region selector. Identity Center lives in one Region.
2. Open **IAM Identity Center** and choose **Enable**.
3. Choose to enable it with AWS Organizations. This creates an organization with your account as its management account. That's expected, and step 8 explains where it leads. (The other choice, an account instance, can't grant access to AWS accounts, so it's no use here.)
4. On the dashboard, copy the **AWS access portal URL**. It looks like `https://d-xxxxxxxxxx.awsapps.com/start`.

### 3. Create a user, a permission set and an assignment

A permission set is a template for an IAM role. When you assign a user and a permission set to an account, Identity Center creates a role named `AWSReservedSSO_<permission set>_<random>` in that account, and the user signs in to it.

1. Go to **Users**, choose **Add user**, fill in a username and your email, and choose to send an email with password setup instructions.
2. Go to **Permission sets**, choose **Create permission set**, pick **Predefined permission set**, then **AdministratorAccess**. Set the session duration to 4 hours and create it.
3. Go to **AWS accounts**, tick your account, choose **Assign users or groups**, pick your user, pick **AdministratorAccess**, and submit.
4. Open the invitation email, set a password, and register an MFA device when prompted.
5. Sign out of root. From here on you use the access portal.

AdministratorAccess is broad. That's acceptable in an account that exists only for labs, because the labs create IAM roles and networks. In a real organization you'd give people narrower permission sets, and production would get fewer still. AWS-102 is about writing narrow policies.

### 4. Sign in from the CLI

`aws configure sso` stores the portal URL and the role you picked in `~/.aws/config`. It never writes an access key to disk.

```bash
aws configure sso
```

It asks a few questions and opens a browser to approve the sign-in. Answer them like this, using your own portal URL:

```text
SSO session name (Recommended): labs
SSO start URL [None]: https://d-xxxxxxxxxx.awsapps.com/start
SSO region [None]: us-east-1
SSO registration scopes [sso:account:access]:
```

After you approve in the browser, the CLI lists your account and the AdministratorAccess role (with one of each it picks them for you). Then:

```text
Default client Region [None]: us-east-1
CLI default output format [None]: json
Profile name [AdministratorAccess-111122223333]: labs
```

Make it the default for this shell and check who you are:

```bash
export AWS_PROFILE=labs
aws sts get-caller-identity
```

The `Arn` should look like `arn:aws:sts::111122223333:assumed-role/AWSReservedSSO_AdministratorAccess_0123456789abcdef/your-username`. The credentials expire with the session; when a command says the token has expired, run `aws sso login`. Terraform picks up the same profile from `AWS_PROFILE`.

### 5. Write the Terraform for the guardrails

If you created the `labs` budget from the prerequisites page with the CLI, delete it now so Terraform owns the only one:

```bash
aws budgets delete-budget \
  --account-id "$(aws sts get-caller-identity --query Account --output text)" \
  --budget-name labs
```

Make a directory and create the files below. `versions.tf` pins Terraform and the provider, points state at your S3 bucket, and tags everything through `default_tags`. The backend block leaves out the bucket name so you can pass your own at `init`.

```bash
mkdir aws-101-account-guardrails && cd aws-101-account-guardrails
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
    key          = "aws-labs/aws-101/terraform.tfstate"
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "aws-101"
    }
  }
}
```

Create `variables.tf`. The alert email has no default; you'll pass it through an environment variable so it stays out of the repo.

```hcl
variable "region" {
  description = "Region for the trail's home and the log bucket."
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

variable "alert_email" {
  description = "Address that receives budget alerts. Set it with TF_VAR_alert_email."
  type        = string
}

variable "monthly_budget_usd" {
  description = "Monthly spend, in US dollars, that the budget alerts against."
  type        = number
  default     = 10
}

variable "log_retention_days" {
  description = "Days to keep CloudTrail log files before S3 deletes them."
  type        = number
  default     = 90
}
```

Create `main.tf`:

```hcl
data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  trail_name = "${var.project}-trail"
  trail_arn  = "arn:aws:cloudtrail:${var.region}:${local.account_id}:trail/${local.trail_name}"
}

resource "aws_budgets_budget" "monthly" {
  name         = "${var.project}-monthly"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_usd)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 80
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.alert_email]
  }
}

resource "aws_s3_bucket" "trail" {
  bucket        = "${var.project}-cloudtrail-${local.account_id}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "trail" {
  bucket = aws_s3_bucket.trail.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "trail" {
  bucket = aws_s3_bucket.trail.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "trail" {
  bucket = aws_s3_bucket.trail.id

  rule {
    id     = "expire-old-logs"
    status = "Enabled"

    filter {}

    expiration {
      days = var.log_retention_days
    }
  }
}

data "aws_iam_policy_document" "trail_bucket" {
  statement {
    sid       = "AWSCloudTrailAclCheck"
    actions   = ["s3:GetBucketAcl"]
    resources = [aws_s3_bucket.trail.arn]

    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.trail_arn]
    }
  }

  statement {
    sid       = "AWSCloudTrailWrite"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.trail.arn}/AWSLogs/${local.account_id}/*"]

    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.trail_arn]
    }

    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }
  }

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.trail.arn, "${aws_s3_bucket.trail.arn}/*"]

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

resource "aws_s3_bucket_policy" "trail" {
  bucket = aws_s3_bucket.trail.id
  policy = data.aws_iam_policy_document.trail_bucket.json

  depends_on = [aws_s3_bucket_public_access_block.trail]
}

resource "aws_cloudtrail" "main" {
  name                          = local.trail_name
  s3_bucket_name                = aws_s3_bucket.trail.id
  is_multi_region_trail         = true
  include_global_service_events = true
  enable_log_file_validation    = true

  depends_on = [aws_s3_bucket_policy.trail]
}
```

A few things to notice in `main.tf`:

1. The budget sends two alerts: one when actual spend passes 80% of the limit, and one when AWS forecasts you'll pass 100% by month end. The forecast alert is the one that catches a forgotten NAT gateway early.
2. The bucket policy lets the CloudTrail service write, but only for this trail (the `aws:SourceArn` condition). Without that condition, any trail in any account could write to your bucket if it knew the name. The trail ARN is built as a string in `locals` because the trail itself can't exist until the policy does.
3. `is_multi_region_trail` records API calls in every Region, including the ones you never use. Those are exactly where an attacker with stolen credentials would start crypto miners.
4. `enable_log_file_validation` writes signed digest files so you can prove later that nobody edited or deleted a log file.
5. `force_destroy` lets `terraform destroy` empty the bucket. You'd leave it off for a real audit bucket; it's here so cleanup works.

Create `outputs.tf`:

```hcl
output "trail_name" {
  description = "Name of the CloudTrail trail."
  value       = aws_cloudtrail.main.name
}

output "trail_bucket" {
  description = "Bucket that receives CloudTrail log files."
  value       = aws_s3_bucket.trail.id
}

output "budget_name" {
  description = "Name of the monthly cost budget."
  value       = aws_budgets_budget.monthly.name
}
```

### 6. Apply it

Set the state bucket and your email, then init, plan and apply:

```bash
export TF_STATE_BUCKET=your-state-bucket-name
export TF_VAR_alert_email=you@example.com

terraform init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="region=us-east-1"
terraform plan
terraform apply
```

The plan should show 7 resources to add: the budget, the bucket and its four settings resources (public access block, ownership controls, lifecycle, policy), and the trail.

### 7. Generate an event and find it

Anything you do now is recorded. Run a harmless call, then look it up in CloudTrail's event history (which works for 90 days even without a trail) and in the log files the trail writes:

```bash
aws s3 ls > /dev/null

aws cloudtrail lookup-events \
  --lookup-attributes AttributeKey=EventName,AttributeValue=ListBuckets \
  --max-results 1 \
  --query 'Events[0].[EventTime,Username]'
```

Event history is a convenience with a 90-day limit and no protection against someone with admin rights. The trail's files in S3 are your durable copy, and in a multi-account setup they'd go to a separate log account that admins in the workload accounts can't touch.

### 8. Where this leads: one account per environment

You now have an organization with one account in it. Real setups add more accounts, typically a dev, a test and a prod account for each workload, plus a log archive account and a security account. Accounts are the strongest isolation boundary AWS has: a mistake or a compromised credential in dev can't reach prod, each account's bill is separate, and you can apply service control policies (SCPs) that cap what even an admin in a member account can do. Identity Center then gives each person different permission sets in different accounts.

The Terraform environments labs (tf-2xx) and the CI/CD labs (cicd-1xx) promote the same code through dev and prod. Doing that across separate accounts is the end state; this track keeps to one account to stay cheap and simple. Ticket 13 on the [AWS 200 practice tickets](./AWS200.md) page has you add a second account and an SCP.

## Verify

```bash
aws cloudtrail get-trail-status --name aws-labs-trail --query IsLogging

aws budgets describe-budgets \
  --account-id "$(aws sts get-caller-identity --query Account --output text)" \
  --query 'Budgets[].[BudgetName,BudgetLimit.Amount]' --output text

aws s3 ls "s3://$(terraform output -raw trail_bucket)/AWSLogs/" --recursive | head -5
```

The first command prints `true`. The second prints `aws-labs-monthly` and its limit of 10. The third lists `.json.gz` files under `AWSLogs/<account-id>/CloudTrail/<region>/<date>/`; CloudTrail delivers files every few minutes, so give it 15 minutes after the apply if the list is empty.

## Cleanup

Keep the budget and the trail while you work through the rest of the track. They cost next to nothing and they're the point of this lab. When you're finished with the account:

```bash
terraform destroy
```

Leave Identity Center, your user and root MFA in place. To stop using the account entirely, close it from the account menu while signed in as root.

## Going further

- Add an SNS topic as a second budget subscriber and route it to a chat channel.
- Run `aws cloudtrail validate-logs` against the trail after a few hours and read what it checks.
- Create a second permission set with `ReadOnlyAccess` and assign it to yourself. Use it by default and switch to admin only when you need to change something.
- Turn on Cost Explorer and activate `Project` and `Environment` as cost allocation tags so later labs show up by tag.
