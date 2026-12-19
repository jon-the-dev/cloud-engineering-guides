# AWS-105: Secrets and configuration

You store a secret in SSM Parameter Store from the CLI, so it never touches Terraform, then deploy a Lambda function whose role can read exactly that one parameter and nothing else. The function reads it at runtime and proves it got it without ever printing it.

## Objectives

- Choose between SSM Parameter Store and Secrets Manager, and say what each costs
- Create a `SecureString` parameter outside Terraform and explain why
- Scope an execution role to a single parameter ARN
- Read a secret at runtime from code instead of baking it into configuration
- Show that the role is denied every other parameter

## Prerequisites

- [AWS-102: IAM roles and least privilege](./aws-102-iam-roles.md)
- `openssl` (preinstalled on macOS and most Linux distributions), to generate a random value
- `TF_STATE_BUCKET` set as described in [Before you start](../AWS.md#before-you-start)
- Code: [`labs/aws/aws-105-secrets-config`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/aws/aws-105-secrets-config)

## Cost

About $0.00. Standard parameters are free, including `SecureString` parameters encrypted with the AWS managed key. A few Lambda invocations and a week of logs fall within the free tier. Nothing bills by the hour.

## Parameter Store or Secrets Manager

Both store encrypted values and both are read with an IAM-authorized API call. They differ in price and in what they do for you:

| | Parameter Store (standard) | Secrets Manager |
| --- | --- | --- |
| Storage price | Free (advanced parameters $0.05 a month each) | $0.40 per secret a month |
| API calls | Free at standard throughput | $0.05 per 10,000 |
| Max value size | 4 KB (8 KB advanced) | 64 KB |
| Automatic rotation | No | Yes, with built-in rotation for RDS, Aurora, Redshift and DocumentDB |
| Cross-Region replication | No | Yes |
| Resource policies for cross-account access | No (advanced tier can be shared through AWS RAM) | Yes |

Use Parameter Store for configuration and for secrets you rotate by hand. Use Secrets Manager when you want rotation done for you, most often a database password; RDS can even create and rotate the master password in Secrets Manager for you (`manage_master_user_password` in Terraform). At ten secrets, the difference is $4 a month, so pick on features, not price.

Plain configuration (a feature flag, an API base URL) goes in a `String` parameter. Anything that would hurt if it leaked goes in a `SecureString`, which is encrypted with KMS.

## Steps

### 1. Create the secret outside Terraform

Everything Terraform manages ends up in its state file, in plain text, including the value of an `aws_ssm_parameter` you create with Terraform. Anyone who can read the state bucket can read the secret. So create the value with the CLI, and let Terraform refer to the parameter only by name.

```bash
aws ssm put-parameter \
  --name /aws-labs/dev/db-password \
  --type SecureString \
  --value "$(openssl rand -base64 24)"
```

The value goes straight from `openssl` to the API; it's not in your shell history or on disk. With no `--key-id`, Parameter Store encrypts it with the AWS managed key `aws/ssm`.

The path is a convention worth keeping: `/<app>/<environment>/<name>`. It lets you grant a role everything under `/aws-labs/dev/` with one wildcard, and it keeps dev and prod values apart by construction.

Terraform 1.11 added write-only arguments, which let Terraform set a value without storing it in state. They're useful when Terraform must create the secret; the Terraform environments labs (tf-2xx) cover keeping secrets out of state in more depth. Creating it out-of-band, as here, is still the simplest pattern when a person or a rotation job owns the value.

Check it's there without revealing it:

```bash
aws ssm get-parameter --name /aws-labs/dev/db-password \
  --query 'Parameter.[Name,Type,Version]' --output text
```

### 2. Write the function

The function reads the parameter named in its environment, or one passed in the event, and returns its length and a short hash. Never log or return the secret itself; Lambda logs go to CloudWatch, where far more people can read them than should see a password.

```bash
mkdir -p aws-105-secrets-config/src && cd aws-105-secrets-config
```

Create `src/handler.py`:

```python
"""Read one SecureString parameter at runtime and report on it without printing it."""

import hashlib
import os

import boto3

ssm = boto3.client("ssm")


def handler(event, context):
    """Fetch the parameter named in the event, or the default from the environment.

    Returns the parameter's name, version, length and a short fingerprint so you can
    confirm which value the function received without the value appearing in logs.
    """
    name = event.get("name", os.environ["PARAMETER_NAME"])
    response = ssm.get_parameter(Name=name, WithDecryption=True)
    value = response["Parameter"]["Value"]
    return {
        "name": name,
        "version": response["Parameter"]["Version"],
        "length": len(value),
        "sha256_prefix": hashlib.sha256(value.encode()).hexdigest()[:8],
    }
```

The function fetches the value on each call. For a busy function you'd cache it for a few minutes, or use the AWS Parameters and Secrets Lambda Extension, which caches for you. Don't put the secret itself in a Lambda environment variable: anyone with `lambda:GetFunctionConfiguration` can read those, and so can Terraform's state.

### 3. Write the Terraform

Create `versions.tf`. This lab also uses the `archive` provider to zip the function:

```hcl
terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.8"
    }
  }

  backend "s3" {
    key          = "aws-labs/aws-105/terraform.tfstate"
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "aws-105"
    }
  }
}
```

Create `variables.tf`:

```hcl
variable "region" {
  description = "Region the parameter and function live in."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Value of the Project tag."
  type        = string
  default     = "aws-labs"
}

variable "environment" {
  description = "Value of the Environment tag and part of the parameter path."
  type        = string
  default     = "dev"
}

variable "parameter_name" {
  description = "Name of the SecureString parameter you created with the CLI. Terraform never reads its value."
  type        = string
  default     = "/aws-labs/dev/db-password"
}
```

Create `main.tf`:

```hcl
data "aws_caller_identity" "current" {}

locals {
  name          = "aws-105-config-reader"
  parameter_arn = "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter${var.parameter_name}"
}

data "archive_file" "function" {
  type        = "zip"
  source_file = "${path.module}/src/handler.py"
  output_path = "${path.module}/build/function.zip"
}

resource "aws_cloudwatch_log_group" "function" {
  name              = "/aws/lambda/${local.name}"
  retention_in_days = 7
}

data "aws_iam_policy_document" "lambda_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "function" {
  name               = local.name
  assume_role_policy = data.aws_iam_policy_document.lambda_trust.json
}

data "aws_iam_policy_document" "function" {
  statement {
    sid       = "ReadOneParameter"
    actions   = ["ssm:GetParameter"]
    resources = [local.parameter_arn]
  }

  statement {
    sid       = "WriteOwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.function.arn}:*"]
  }
}

resource "aws_iam_role_policy" "function" {
  name   = "read-config"
  role   = aws_iam_role.function.id
  policy = data.aws_iam_policy_document.function.json
}

resource "aws_lambda_function" "reader" {
  function_name    = local.name
  role             = aws_iam_role.function.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "handler.handler"
  filename         = data.archive_file.function.output_path
  source_code_hash = data.archive_file.function.output_base64sha256
  timeout          = 10

  environment {
    variables = {
      PARAMETER_NAME = var.parameter_name
    }
  }

  depends_on = [aws_cloudwatch_log_group.function, aws_iam_role_policy.function]
}
```

The role's policy has one statement for SSM: `ssm:GetParameter` on one exact ARN. Note how a parameter ARN is built. The name starts with `/`, so the ARN is `...:parameter/aws-labs/dev/db-password`, with no extra slash after `parameter`.

There's no `kms:Decrypt` in the policy. The AWS managed key `aws/ssm` has a key policy that already lets principals in your account decrypt through Parameter Store. If you encrypt with your own customer managed key instead, add `kms:Decrypt` on that key's ARN, and only that key.

The log permissions are scoped to the function's own log group, which Terraform creates with a 7-day retention. Left to Lambda, the group would be created on first invocation with logs kept forever.

Create `outputs.tf`:

```hcl
output "function_name" {
  description = "Name of the Lambda function that reads the parameter."
  value       = aws_lambda_function.reader.function_name
}

output "role_arn" {
  description = "ARN of the function's execution role."
  value       = aws_iam_role.function.arn
}

output "parameter_arn" {
  description = "The one parameter ARN the role may read."
  value       = local.parameter_arn
}
```

### 4. Apply

```bash
terraform init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="region=us-east-1"
terraform apply
```

Run `terraform show | grep -i password`. The only matches are the parameter name; the value isn't anywhere in state.

### 5. Read the secret at runtime

```bash
aws lambda invoke \
  --function-name "$(terraform output -raw function_name)" \
  --payload '{}' \
  --cli-binary-format raw-in-base64-out \
  response.json && cat response.json
```

The response looks like this, with your own hash:

```json
{"name": "/aws-labs/dev/db-password", "version": 1, "length": 32, "sha256_prefix": "3f9a1c2e"}
```

`openssl rand -base64 24` produces 32 characters, so the length confirms the function decrypted the real value.

### 6. Rotate it by hand

Change the value and invoke again. No deploy needed, because the function reads at runtime:

```bash
aws ssm put-parameter \
  --name /aws-labs/dev/db-password \
  --type SecureString \
  --value "$(openssl rand -base64 24)" \
  --overwrite

aws lambda invoke \
  --function-name "$(terraform output -raw function_name)" \
  --payload '{}' \
  --cli-binary-format raw-in-base64-out \
  response.json && cat response.json
```

`version` is now 2 and the hash has changed.

## Verify

Create a second parameter next to the first, then ask the function to read it:

```bash
aws ssm put-parameter --name /aws-labs/dev/other-secret --type SecureString \
  --value "$(openssl rand -base64 24)"

aws lambda invoke \
  --function-name "$(terraform output -raw function_name)" \
  --payload '{"name": "/aws-labs/dev/other-secret"}' \
  --cli-binary-format raw-in-base64-out \
  denied.json && cat denied.json
```

The invoke reports `"FunctionError": "Unhandled"`, and `denied.json` holds an error whose message includes `AccessDeniedException` and `is not authorized to perform: ssm:GetParameter on resource: ...parameter/aws-labs/dev/other-secret`. Same path, same environment, still denied: the role can read one parameter, not a folder of them.

## Cleanup

```bash
terraform destroy
aws ssm delete-parameters --names /aws-labs/dev/db-password /aws-labs/dev/other-secret
rm -f response.json denied.json
rm -rf build
```

## Going further

- Encrypt a new parameter with a customer managed KMS key, watch the function fail on `kms:Decrypt`, and add the narrowest grant that fixes it. Note that a customer managed key costs $1 a month.
- Add the AWS Parameters and Secrets Lambda Extension as a layer and read through its local cache instead of calling SSM directly.
- Move the secret to Secrets Manager and grant `secretsmanager:GetSecretValue` on its ARN. Secrets Manager adds a random suffix to every secret ARN, so find out how to write a policy that survives the secret being recreated.
