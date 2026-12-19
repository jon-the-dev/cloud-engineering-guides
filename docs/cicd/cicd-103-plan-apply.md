# CICD-103: Plan on PR, apply on merge

You'll make Terraform changes reviewable. A pull request posts the plan, so the reviewer sees what will change in AWS. Merging applies exactly that plan, once, from the pipeline.

## Objectives

- Run `terraform plan` on every pull request and read the result in the job summary
- Save a plan as an artifact and apply that exact file after merge
- Stop two applies from running at once
- Give the plan job a read-only role and the apply job a separate one
- Set least-privilege `permissions` on each job

## Prerequisites

- [CICD-102: OIDC to AWS](./cicd-102-oidc-to-aws.md), with the `cicd-lab-apply` role, the `AWS_APPLY_ROLE_ARN` variable, and the state bucket
- Terraform state basics. If you've done tf-104 (remote state) the backend block here will look familiar
- Code: [`labs/cicd/cicd-103-plan-apply`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/cicd/cicd-103-plan-apply)

## Cost

Under $0.01 if you clean up the same day. The dev environment is a private S3 bucket and a CloudFront distribution. Neither bills by the hour: you pay for stored objects and requests, and a few HTML files fall well inside CloudFront's free allowance. Leaving it running for a month costs pennies.

## How the pipeline works

Two events, one workflow:

1. On a pull request, the `plan` job assumes a read-only role, runs `terraform plan`, and writes the plan into the run's job summary. Nothing is changed in AWS.
2. After the merge, a push to `main` runs the same `plan` job, uploads the plan file as an artifact, and a second `apply` job downloads that file and runs `terraform apply` on it.

Applying a saved plan matters for two reasons. The change that runs is the change that was shown, not whatever Terraform computes a minute later. And Terraform refuses to apply a plan if the state moved since it was made, so a stale approval can't do damage.

Why plan again on `main` instead of applying the plan from the pull request? The pull request plan was computed against the merge of your branch and the `main` of that moment. By the time you merge, `main` may have moved. Re-planning on `main` and applying that result keeps the plan and the apply in the same run, a minute apart.

## Steps

These commands use `STATE_BUCKET` from lab 102. If you opened a new terminal, set it again:

```bash
STATE_BUCKET="cicd-lab-tfstate-$(aws sts get-caller-identity --query Account --output text)"
```

### 1. Update the bootstrap stack

Branch off `main` and replace three files in `bootstrap/`. `versions.tf` doesn't change.

```bash
git switch main && git pull
git switch -c add-plan-apply
```

`bootstrap/variables.tf` gains the state bucket, because the roles now grant access to it:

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

variable "state_bucket" {
  type        = string
  description = "Name of the S3 bucket that holds Terraform state."
}
```

`bootstrap/main.tf` adds a read-only plan role and gives the apply role a permissions policy. The pieces to notice are described after the code.

```hcl
locals {
  repo      = var.github_repo
  oidc_host = "token.actions.githubusercontent.com"
  state_arn = "arn:aws:s3:::${var.state_bucket}"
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

data "aws_iam_policy_document" "plan_trust" {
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
      values = [
        "repo:${local.repo}:pull_request",
        "repo:${local.repo}:ref:refs/heads/main",
      ]
    }
  }
}

data "aws_iam_policy_document" "plan" {
  statement {
    sid       = "ReadLabBuckets"
    actions   = ["s3:Get*", "s3:List*"]
    resources = ["arn:aws:s3:::cicd-lab-dev-*", "arn:aws:s3:::cicd-lab-dev-*/*"]
  }

  statement {
    sid       = "ReadCloudFront"
    actions   = ["cloudfront:Get*", "cloudfront:List*"]
    resources = ["*"]
  }

  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject"]
    resources = ["${local.state_arn}/cicd-lab/dev/*"]
  }

  statement {
    sid       = "ListStateBucket"
    actions   = ["s3:ListBucket"]
    resources = [local.state_arn]
  }
}

resource "aws_iam_role" "plan" {
  name               = "cicd-lab-plan"
  description        = "Read-only. Assumed by pull request and main branch plan jobs."
  assume_role_policy = data.aws_iam_policy_document.plan_trust.json
}

resource "aws_iam_role_policy" "plan" {
  name   = "plan"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.plan.json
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

data "aws_iam_policy_document" "apply" {
  statement {
    sid       = "ManageDevBucket"
    actions   = ["s3:*"]
    resources = ["arn:aws:s3:::cicd-lab-dev-*", "arn:aws:s3:::cicd-lab-dev-*/*"]
  }

  statement {
    sid       = "ManageCloudFront"
    actions   = ["cloudfront:*"]
    resources = ["*"]
  }

  statement {
    sid       = "ReadWriteDevState"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.state_arn}/cicd-lab/dev/*"]
  }

  statement {
    sid       = "ListStateBucket"
    actions   = ["s3:ListBucket"]
    resources = [local.state_arn]
  }
}

resource "aws_iam_role" "apply" {
  name               = "cicd-lab-apply"
  description        = "Applies the dev environment. Assumed only by jobs running on main."
  assume_role_policy = data.aws_iam_policy_document.apply_trust.json
}

resource "aws_iam_role_policy" "apply" {
  name   = "apply"
  role   = aws_iam_role.apply.id
  policy = data.aws_iam_policy_document.apply.json
}
```

`bootstrap/outputs.tf`:

```hcl
output "plan_role_arn" {
  description = "Read-only role for pull request plans."
  value       = aws_iam_role.plan.arn
}

output "apply_role_arn" {
  description = "Role that applies changes from the main branch."
  value       = aws_iam_role.apply.arn
}
```

The plan role is trusted by jobs on pull requests and on `main`. That's a wide door, because anyone with write access can open a pull request that edits a workflow file and runs it. So the role behind that door can only read. It can read the dev buckets, read CloudFront, and read the dev state file. It can't write to anything, which is also why the plan job passes `-lock=false`: taking the state lock means writing a lockfile object, and a speculative plan doesn't need one.

The apply role is trusted only by jobs on `main`, and its policy allows changes to `cicd-lab-dev-*` buckets, to CloudFront, and to the dev state key. Two limits to be honest about. CloudFront has no useful name-based resource scoping, so `cloudfront:*` on `*` is the pragmatic grant here. And `s3:ListBucket` on the state bucket can't be narrowed to one key prefix without breaking the backend's missing-key check, so the role can list that bucket. In a real organization, dev and prod are separate AWS accounts and these shortcuts disappear. This lab shares one account to keep the cost and setup small.

If a plan or apply later fails with an `AccessDenied` that names an action, the error is telling you which permission to add. Reading that message is part of the job.

### 2. Apply it from your laptop

```bash
cd bootstrap
OWNER=$(gh api user -q .login)

terraform init -backend-config="bucket=$STATE_BUCKET"
terraform apply -var "github_repo=$OWNER/cicd-lab" -var "state_bucket=$STATE_BUCKET"
```

The plan should end with `Plan: 3 to add, 1 to change, 0 to destroy.`: the plan role and two role policies are new, and the apply role's description changes in place.

Hand the plan role and the state bucket to GitHub:

```bash
gh variable set AWS_PLAN_ROLE_ARN --body "$(terraform output -raw plan_role_arn)"
gh variable set TF_STATE_BUCKET --body "$STATE_BUCKET"
cd ..
```

`AWS_APPLY_ROLE_ARN` from lab 102 already points at the right role.

### 3. Write the workflow

```bash
cat > .github/workflows/terraform.yml <<'YAML'
name: terraform

on:
  pull_request:
  push:
    branches: [main]

permissions:
  contents: read

concurrency:
  group: terraform-${{ github.event_name == 'pull_request' && github.head_ref || 'main' }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}

env:
  AWS_REGION: us-east-1
  TF_IN_AUTOMATION: "true"
  TF_INPUT: "false"
  TF_STATE_BUCKET: ${{ vars.TF_STATE_BUCKET }}

jobs:
  plan:
    runs-on: ubuntu-latest
    timeout-minutes: 15
    permissions:
      contents: read
      id-token: write
    defaults:
      run:
        working-directory: envs/dev
    steps:
      - uses: actions/checkout@v7

      - uses: hashicorp/setup-terraform@v4
        with:
          terraform_version: "1.17.3"
          terraform_wrapper: false

      - uses: aws-actions/configure-aws-credentials@v6
        with:
          role-to-assume: ${{ vars.AWS_PLAN_ROLE_ARN }}
          aws-region: ${{ env.AWS_REGION }}

      - name: Init
        run: terraform init -backend-config="bucket=${TF_STATE_BUCKET}"

      - name: Plan
        run: terraform plan -lock=false -out=tfplan

      - name: Post plan to job summary
        run: |
          {
            echo '### Terraform plan: dev'
            echo '```text'
            terraform show -no-color tfplan
            echo '```'
          } >> "${GITHUB_STEP_SUMMARY}"

      - name: Save plan
        if: github.event_name == 'push'
        uses: actions/upload-artifact@v7
        with:
          name: tfplan
          path: envs/dev/tfplan
          retention-days: 1
          if-no-files-found: error

  apply:
    if: github.event_name == 'push'
    needs: plan
    runs-on: ubuntu-latest
    timeout-minutes: 30
    permissions:
      contents: read
      id-token: write
    defaults:
      run:
        working-directory: envs/dev
    steps:
      - uses: actions/checkout@v7

      - uses: hashicorp/setup-terraform@v4
        with:
          terraform_version: "1.17.3"
          terraform_wrapper: false

      - uses: actions/download-artifact@v8
        with:
          name: tfplan
          path: envs/dev

      - uses: aws-actions/configure-aws-credentials@v6
        with:
          role-to-assume: ${{ vars.AWS_APPLY_ROLE_ARN }}
          aws-region: ${{ env.AWS_REGION }}

      - name: Init
        run: terraform init -backend-config="bucket=${TF_STATE_BUCKET}"

      - name: Apply the saved plan
        run: terraform apply tfplan
YAML
```

Walk through it from the top.

The `concurrency` group is `terraform-<branch>` for pull requests and a single `terraform-main` group for pushes. Pull request runs cancel their own predecessors, so a new push replaces a stale plan. Runs on `main` never cancel each other (`cancel-in-progress` is false for pushes), so an apply that has started always finishes. A second merge waits in line behind the first. If a third arrives while one is waiting, GitHub keeps only the newest waiting run, which is fine here because that run plans from the latest `main` anyway.

Top-level `permissions` is `contents: read`. Each job restates it and adds `id-token: write`, the minimum needed to ask AWS for credentials. A job that doesn't need to authenticate to AWS shouldn't have that permission.

`terraform init -backend-config="bucket=${TF_STATE_BUCKET}"` completes the partial backend in `envs/dev/versions.tf`. The bucket name arrives through an environment variable rather than an inline `${{ }}` expression, so the value is never spliced into the script text.

`terraform plan -lock=false -out=tfplan` writes the binary plan. The next step turns it into readable text with `terraform show` and appends that to `GITHUB_STEP_SUMMARY`, which GitHub renders on the run's summary page. `-no-color` keeps escape codes out of the markdown.

The `Save plan` step only runs on `push`, and it sets `retention-days: 1`. Never leave retention at the repository default, which is 90 days: artifacts count against your storage quota. One day is enough because the apply job consumes the plan in the same run. A plan file can also contain sensitive values. In a public repository, anyone can download artifacts, so only upload plans from stacks whose plans hold nothing you'd mind publishing, which is true of this one.

The `apply` job needs `plan`, runs only on push, checks out the same commit, downloads the artifact into the same directory, and runs `terraform apply tfplan`. Because it applies a file, Terraform doesn't prompt and doesn't recompute. It uses `hashicorp/setup-terraform` with the same pinned version as the plan job, and the committed `.terraform.lock.hcl` pins the same provider build. A plan file only applies under the Terraform and provider versions that made it.

### 4. Require the plan on pull requests

Add the new job to the required checks next to `checks`:

```bash
gh api -X PUT "repos/$OWNER/cicd-lab/branches/main/protection" --input - <<'JSON'
{
  "required_status_checks": { "strict": true, "contexts": ["checks", "plan"] },
  "enforce_admins": true,
  "required_pull_request_reviews": { "required_approving_review_count": 0 },
  "required_linear_history": true,
  "restrictions": null
}
JSON
```

### 5. Open the pull request and read the plan

```bash
git add .
git commit -m "Add plan and apply pipeline for dev"
git push -u origin add-plan-apply
gh pr create --fill
gh pr checks --watch
```

When `plan` goes green, open the run's summary page (`gh run view --web`) and scroll to the plan. Read it the way a reviewer would. First the last line, `Plan: 7 to add, 0 to change, 0 to destroy.`, since this is a fresh environment and everything is new: the bucket, its public access block, the Origin Access Control, the distribution, the bucket policy, and two objects. Then the symbols: `+` creates, `~` changes in place, `-/+` replaces (this is the one to slow down for), `-` destroys. Then anything marked `(known after apply)`, which is a value AWS decides.

### 6. Merge and watch it apply

```bash
gh pr merge --squash --delete-branch
gh run watch
```

Pick the run for the push to `main`. `plan` finishes first, then `apply`. CloudFront takes several minutes to deploy a new distribution, so the apply step can sit for five to ten minutes. When it finishes, the log ends with `Apply complete! Resources: 7 added, 0 changed, 0 destroyed.`

### 7. Change something and watch the whole loop

```bash
git switch main && git pull
git switch -c update-copy
sed -i.bak 's/You deployed this page with Terraform./You deployed this page through a pipeline./' website/index.html
rm website/index.html.bak
git commit -am "Update homepage copy"
git push -u origin update-copy
gh pr create --fill
gh pr checks --watch
```

This time the plan should show one change, an in-place update to the `index.html` object. The reviewer's question is "does this plan match what the diff says it does?" Here it does. Merge it and watch the apply finish in seconds.

### 8. Watch a stale plan fail

Open the Actions page, find the run from step 6, and re-run only its `apply` job. Its artifact is still there (retention is one day), but the state has moved since, so Terraform refuses:

```text
Error: Saved plan is stale

The given plan file can no longer be applied because the state was changed by
another operation after the plan was created.
```

That refusal is the feature. The old approval can't be replayed against a newer world.

## Verify

```bash
terraform -chdir=envs/dev init -backend-config="bucket=$STATE_BUCKET"
URL=$(terraform -chdir=envs/dev output -raw url)
BUCKET=$(terraform -chdir=envs/dev output -raw bucket_name)

curl -s "$URL"
curl -s -o /dev/null -w '%{http_code}\n' "https://$BUCKET.s3.us-east-1.amazonaws.com/index.html"
```

The first request returns your page through CloudFront. The second returns `403`: the bucket is private and only the distribution can read it.

## Cleanup

Lab 104 builds a second environment next to this one and reuses dev, so keep it until you finish the track. To remove it now, from your laptop with your own credentials:

```bash
terraform -chdir=envs/dev destroy
```

The next push to `main` would create it again.

## Going further

- Post the plan as a pull request comment with `actions/github-script`. The job needs `pull-requests: write`, and you'll have to truncate the text to GitHub's 65,536 character comment limit.
- Add `-detailed-exitcode` to the plan and skip the apply job when nothing changed.
- Raise the required approving review count to 1 so a teammate reads the plan before anything merges.
