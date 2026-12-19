# CICD-102: OIDC to AWS

You'll let a GitHub Actions job get temporary AWS credentials without a stored access key. The trust is defined in Terraform and scoped to one repository and one branch, so a workflow anywhere else on GitHub can't use it.

## Objectives

- Explain why static AWS keys in GitHub secrets are the wrong answer
- Create the GitHub OIDC provider and a deploy role in Terraform
- Scope the role's trust policy with the `sub` claim
- Authenticate from a workflow and prove it with `aws sts get-caller-identity`
- Recognize the common trust policy mistakes from their error messages

## Prerequisites

- [CICD-101: First pipeline](./cicd-101-first-pipeline.md), including the `cicd-lab` repository and its protected `main`
- An AWS account you can afford to break, signed in with a role or SSO (see [Prerequisites](../getting-started/prerequisites.md)), allowed to create IAM roles and OIDC providers
- Code: [`labs/cicd/cicd-102-oidc-to-aws`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/cicd/cicd-102-oidc-to-aws)

## Cost

About $0.00. IAM roles and OIDC providers are free, and the state bucket costs a fraction of a cent a month. The workflow runs on GitHub-hosted runners.

## Why not an access key in a secret

The tempting setup is an IAM user, an access key, and two repository secrets. It works, and it fails in predictable ways. The key never expires, so it's valid on the day someone copies it out of a build log, a developer laptop, or a compromised third-party action. Nothing ties it to a repository or branch, so every workflow that can read the secret has the full permissions of the user, including a workflow in a pull request branch. Rotating it means touching AWS and GitHub in lockstep, which is why it doesn't happen. And the prerequisites page already told you not to create IAM users.

OIDC replaces the stored key with a handshake you can reason about:

1. The job asks GitHub for an ID token. This is only possible when the workflow grants `id-token: write`.
2. The token is a signed JWT whose claims describe the run: which repository, which branch or environment, which workflow.
3. `aws-actions/configure-aws-credentials` sends the token to AWS STS with `AssumeRoleWithWebIdentity` for the role you named.
4. AWS checks the token's signature against GitHub's published keys (that's what the OIDC provider in your account is for), then evaluates the role's trust policy against the claims.
5. If the conditions match, STS returns credentials that expire in an hour, and the action exports them to the job.

Nothing secret is stored anywhere. The only thing you configure in GitHub is the role's ARN, which isn't a secret.

## The `sub` claim decides who gets in

The trust policy's real work is done by the token's `sub` (subject) claim, and its value depends on what kind of job is asking:

| The job | Its `sub` |
| --- | --- |
| Runs on the `main` branch | `repo:OWNER/REPO:ref:refs/heads/main` |
| Runs for a pull request | `repo:OWNER/REPO:pull_request` |
| Targets a GitHub environment named `prod` | `repo:OWNER/REPO:environment:prod` |
| Runs for the tag `v1.0.0` | `repo:OWNER/REPO:ref:refs/tags/v1.0.0` |

A job that names an environment gets the environment form of `sub` even when it runs on `main`. The branch no longer appears in the claim. You'll use that in cicd-104.

## Steps

### 1. Create a bucket for Terraform state

The bootstrap stack keeps its state in S3 with a lockfile, as every stack in this track does. If you finished tf-104 (remote state), reuse that bucket and skip to the next step. Otherwise create one:

```bash
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
STATE_BUCKET="cicd-lab-tfstate-$ACCOUNT"

aws s3api create-bucket --bucket "$STATE_BUCKET" --region us-east-1
aws s3api put-bucket-versioning --bucket "$STATE_BUCKET" \
  --versioning-configuration Status=Enabled
aws s3api put-public-access-block --bucket "$STATE_BUCKET" \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
```

### 2. Write the bootstrap stack

This stack lives in your `cicd-lab` repo under `bootstrap/`. You apply it yourself, from your laptop, because it creates the thing that lets pipelines apply. Something has to exist before the pipeline can.

From the root of `cicd-lab`:

```bash
git switch -c add-oidc
mkdir bootstrap
```

Create each file below with the contents shown.

`bootstrap/versions.tf` pins Terraform and the provider and sets the state location. The backend has a key but no bucket, so the same code works for anyone. You pass the bucket when you run `init`.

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
    key          = "cicd-lab/bootstrap/terraform.tfstate"
    region       = "us-east-1"
    use_lockfile = true
  }
}
```

`bootstrap/variables.tf` takes the repository as `owner/name`. The validation catches a typo here, where it's cheap, instead of in a trust policy that silently matches nothing.

```hcl
variable "region" {
  type        = string
  description = "AWS region."
  default     = "us-east-1"
}

variable "github_repo" {
  type        = string
  description = "Repository allowed to deploy, as owner/name. Example: octocat/cicd-lab"

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repo))
    error_message = "github_repo must look like owner/name."
  }
}
```

`bootstrap/main.tf` is the lesson. It creates the OIDC provider and one role, and the trust policy has two conditions.

```hcl
locals {
  repo      = var.github_repo
  oidc_host = "token.actions.githubusercontent.com"
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = "cicd-lab"
      Environment = "shared"
      ManagedBy   = "terraform"
    }
  }
}

resource "aws_iam_openid_connect_provider" "github" {
  url            = "https://${local.oidc_host}"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "apply_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["repo:${local.repo}:ref:refs/heads/main"]
    }
  }
}

resource "aws_iam_role" "apply" {
  name               = "cicd-lab-apply"
  description        = "Assumed by GitHub Actions jobs running on main. Has no permissions yet."
  assume_role_policy = data.aws_iam_policy_document.apply_trust.json
}
```

Read the trust policy closely. The principal is the OIDC provider, not an AWS account. The action is `sts:AssumeRoleWithWebIdentity`, not `sts:AssumeRole`. The `aud` condition requires the token to have been minted for STS. The `sub` condition lists exactly one subject, the `main` branch of your repository, and uses `StringEquals` so there's no wildcard to widen by accident.

The role has no permissions policy yet. It can be assumed but can't do anything, which is exactly right for proving the handshake. Lab 103 attaches permissions.

You don't need a thumbprint on the provider. Current AWS validates GitHub's certificate chain itself, and the AWS provider no longer requires one.

`bootstrap/outputs.tf`:

```hcl
output "apply_role_arn" {
  description = "Role that workflows on main can assume."
  value       = aws_iam_role.apply.arn
}
```

### 3. Apply it

```bash
cd bootstrap
OWNER=$(gh api user -q .login)

terraform init -backend-config="bucket=$STATE_BUCKET"
terraform apply -var "github_repo=$OWNER/cicd-lab"
```

Read the plan before you type `yes`. It should end with `Plan: 2 to add, 0 to change, 0 to destroy.`, the provider and the role. Then:

```bash
terraform output apply_role_arn
```

If the apply fails with `EntityAlreadyExists` on the provider, your account already has a GitHub OIDC provider from earlier work. An account can hold only one per URL, so adopt the existing one instead of creating another:

```bash
terraform import aws_iam_openid_connect_provider.github \
  "arn:aws:iam::$ACCOUNT:oidc-provider/token.actions.githubusercontent.com"
```

### 4. Tell GitHub which role to use

The ARN is an identifier, not a credential, so it goes in a repository variable rather than a secret.

```bash
gh variable set AWS_APPLY_ROLE_ARN --body "$(terraform output -raw apply_role_arn)"
cd ..
```

### 5. Write the workflow

```bash
cat > .github/workflows/whoami.yml <<'YAML'
name: whoami

on:
  workflow_dispatch:
  push:
    branches: [main]

permissions:
  contents: read
  id-token: write

jobs:
  whoami:
    runs-on: ubuntu-latest
    timeout-minutes: 5
    steps:
      - uses: aws-actions/configure-aws-credentials@v6
        with:
          role-to-assume: ${{ vars.AWS_APPLY_ROLE_ARN }}
          aws-region: us-east-1

      - name: Show who AWS thinks we are
        run: aws sts get-caller-identity
YAML
```

`permissions: id-token: write` is the switch from step 1 of the handshake. Without it the job can't request a token. It's a permission on the job's own `GITHUB_TOKEN`, so listing `contents: read` next to it is deliberate: setting any permission drops every unlisted one to none.

Commit through a pull request, since `main` is protected:

```bash
git add .
git commit -m "Add OIDC bootstrap and whoami workflow"
git push -u origin add-oidc
gh pr create --fill
gh pr checks --watch
gh pr merge --squash --delete-branch
```

The merge pushes to `main`, which triggers `whoami`.

### 6. Watch it authenticate

```bash
git switch main && git pull
gh run list --workflow whoami.yml --limit 1
gh run view --log
```

In the log, the `Show who AWS thinks we are` step prints a JSON document with the shape below. Look for `assumed-role/cicd-lab-apply/GitHubActions` in the `Arn`, and your own account number:

```json
{
    "UserId": "AROA...:GitHubActions",
    "Account": "123456789012",
    "Arn": "arn:aws:sts::123456789012:assumed-role/cicd-lab-apply/GitHubActions"
}
```

`GitHubActions` is the session name the action chose. In CloudTrail, every call this job makes carries it.

### 7. Prove the scope

A trust policy you haven't seen refuse anything is a trust policy you haven't tested. Run the same workflow from a branch:

```bash
git switch -c not-main
git push -u origin not-main
gh workflow run whoami.yml --ref not-main
gh run watch
```

The run fails at `Configure AWS credentials` with an error containing `Not authorized to perform sts:AssumeRoleWithWebIdentity`. The token's `sub` was `repo:OWNER/cicd-lab:ref:refs/heads/not-main`, which isn't in the trust policy. A job can be allowed to run a workflow and still not be allowed into your account. Clean up the branch:

```bash
git switch main
git push origin --delete not-main
git branch -D not-main
```

### 8. See the claims GitHub sends

When a trust policy rejects you, the fastest fix is to read the claims instead of guessing. Add this temporary step after checkout in any job that has `id-token: write`, and read the log:

```yaml
      - name: Show token claims
        run: |
          curl -sS -H "Authorization: bearer ${ACTIONS_ID_TOKEN_REQUEST_TOKEN}" \
            "${ACTIONS_ID_TOKEN_REQUEST_URL}&audience=sts.amazonaws.com" \
            | jq -r '.value | split(".")[1] | gsub("-";"+") | gsub("_";"/") | @base64d | fromjson | {sub, aud, repository, ref, environment}'
```

It prints only the decoded claims, never the token. Compare `sub` to your trust policy character by character.

## Common trust policy mistakes

| Mistake | What you see | Fix |
| --- | --- | --- |
| No `sub` condition at all | Everything works, which is the problem: any GitHub repository can assume the role | Always require `sub`, and always require `aud` |
| `repo:OWNER/*` or a bare `StringLike` on `repo:*` | Works, but every repo you own can deploy | List exact subjects. Use wildcards only for a deliberate set |
| `sub` written for a branch when the job targets an environment | `Not authorized to perform sts:AssumeRoleWithWebIdentity` | A job with `environment:` sends `repo:O/R:environment:NAME`. Match what the token says |
| Pull request jobs expected to match a branch subject | Same error on PRs only | PRs send `repo:O/R:pull_request`, with no branch |
| Wrong case in owner or repository name | Same error | The match is case-sensitive. Copy the name exactly as GitHub shows it |
| Action set to `sts:AssumeRole` | Same error | Federated principals need `sts:AssumeRoleWithWebIdentity` |
| Missing `id-token: write` | An error naming `ACTIONS_ID_TOKEN_REQUEST_URL` before AWS is ever contacted | Add the permission to the workflow or job |
| Second OIDC provider for the same URL | `EntityAlreadyExists` on apply | Import the existing provider |
| Pull request from a fork | No token is issued, so the credentials step fails | Expected. Fork PRs shouldn't get cloud access |

## Verify

```bash
gh run list --workflow whoami.yml --limit 2
aws iam get-role --role-name cicd-lab-apply \
  --query 'Role.AssumeRolePolicyDocument.Statement[0].Condition'
```

The first command shows a successful run on `main`. The second prints a `StringEquals` condition with `aud` and `sub` keys, with the `sub` value being only `repo:<you>/cicd-lab:ref:refs/heads/main`.

## Cleanup

Keep the bootstrap stack. Lab 103 adds roles to it, and it costs nothing. To remove it now:

```bash
cd bootstrap
terraform destroy -var "github_repo=$OWNER/cicd-lab"
```

The state bucket stays until you delete it at the end of the track (see CICD-105).

## Going further

- Add `repo:OWNER/cicd-lab:environment:dev` to the `sub` list, add an `environment: dev` line to the job, and watch the claim change. cicd-104 builds on this.
- Add a `job_workflow_ref` condition so that only a specific workflow file can assume the role, not any workflow on `main`.
- Read the AWS CloudTrail event for the `AssumeRoleWithWebIdentity` call and find the `sub` in its request parameters.
