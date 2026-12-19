# CICD-104: Environment promotion

You'll build one pipeline that deploys the same commit to dev automatically, then waits for a person to approve before it touches prod. This is the lab the rest of the track exists for. Environment promotion is the practice that lets you ship often without gambling on production.

## Objectives

- Create GitHub Environments for dev and prod, with required reviewers on prod
- Give each environment its own AWS role, trusted by the environment and nothing else
- Keep environment-specific values in environment variables, not in the code
- Define the deploy once as a reusable workflow and call it for each environment
- Promote one commit from dev to prod and prove both environments run it

## Prerequisites

- [CICD-103: Plan on PR, apply on merge](./cicd-103-plan-apply.md), finished and working, with dev deployed
- `jq` installed (`jq --version`)
- A public repository, or a paid GitHub plan. Required reviewers on environments aren't available on private repositories of the free plan
- Code: [`labs/cicd/cicd-104-environment-promotion`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/cicd/cicd-104-environment-promotion)

## Cost

Under $0.01 for the second environment, the same as dev. A private bucket and a CloudFront distribution don't bill by the hour. You pay for storage and requests, and a handful of HTML files rounds to zero.

## What promotion means

Promotion means the commit that ran in dev is the commit that runs in prod. You don't open a second pull request for prod, you don't rebuild, and you don't cherry-pick. The pipeline takes one commit, applies it to dev, checks it, and then applies the same commit to prod. What differs between environments is configuration (names, state, credentials), never code.

Four things hold that together, and each one is enforced in a different place:

| Question | Answered by |
| --- | --- |
| Who may deploy to prod? | Required reviewers on the `prod` environment |
| From which branch? | The environment's deployment branch policy: `main` only |
| Which AWS role does the job get? | The role's trust policy, matching the token's `environment:` subject |
| Which resources can that role touch? | The role's permissions policy and its state key prefix |

The third row is the one people miss. A job that declares `environment: prod` gets the subject `repo:OWNER/REPO:environment:prod`, but only after the environment's protection rules pass: the reviewer approved, the branch is allowed. The prod role trusts that subject and no other. So a workflow edit that adds `environment: prod` still has to get past the reviewer, and a workflow edit that leaves the environment out can't assume the prod role at all. The GitHub gate and the AWS gate are the same gate.

The plan jobs are the exception, and deliberately. They declare no environment, so approvals don't pause them, and they use the read-only plan role. That lets a reviewer read the prod plan before deciding whether to approve the apply.

## Steps

These commands use `STATE_BUCKET` from lab 102. If you opened a new terminal, set it again, along with the repository name:

```bash
STATE_BUCKET="cicd-lab-tfstate-$(aws sts get-caller-identity --query Account --output text)"
OWNER=$(gh api user -q .login)
REPO="$OWNER/cicd-lab"
```

### 1. Add a deploy marker to the module

To prove both environments run the same commit, the site gets a `deployed.json` object recording the environment and the commit SHA. Start a branch and add the marker to the module.

```bash
git switch main && git pull
git switch -c add-prod
```

Append to `modules/site/variables.tf`:

```bash
cat >> modules/site/variables.tf <<'HCL'

variable "git_sha" {
  type        = string
  description = "Commit that produced this deployment, written to deployed.json."
  default     = "local"
}
HCL
```

Append to `modules/site/main.tf`:

```bash
cat >> modules/site/main.tf <<'HCL'

resource "aws_s3_object" "deployed" {
  bucket       = aws_s3_bucket.site.id
  key          = "deployed.json"
  content_type = "application/json"
  content = jsonencode({
    environment = var.environment
    git_sha     = var.git_sha
  })
}
HCL
```

Every pull request plan will now show this object changing, because the SHA is new each time. That noise is the cost of putting a marker in Terraform. Real pipelines often write it in a separate deploy step. Here it's the cheapest way to make a promotion visible.

### 2. Pass the commit into the environments

Replace `envs/dev/main.tf`, and add the variable to `envs/dev/variables.tf`:

```hcl
locals {
  environment = "dev"
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = "cicd-lab"
      Environment = local.environment
      ManagedBy   = "terraform"
    }
  }
}

module "site" {
  source = "../../modules/site"

  environment = local.environment
  content_dir = "${path.root}/../../website"
  git_sha     = var.git_sha
}
```

```bash
cat >> envs/dev/variables.tf <<'HCL'

variable "git_sha" {
  type        = string
  description = "Commit being deployed. The pipeline sets this."
  default     = "local"
}
HCL
```

### 3. Create the prod environment from dev

```bash
mkdir envs/prod
cp envs/dev/*.tf envs/dev/.terraform.lock.hcl envs/prod/
sed -i.bak 's/"dev"/"prod"/; s#cicd-lab/dev/#cicd-lab/prod/#' envs/prod/main.tf envs/prod/versions.tf
rm envs/prod/*.bak
diff -r envs/dev envs/prod
```

The diff prints two differences: the `environment` local and the state key. That's the whole point. If dev and prod differ in more than names and state, they stop being comparable, and what you learned in dev says little about prod. The Terraform track (tf-201, environments) covers the alternatives to directories, such as workspaces, and why this layout is the one to default to.

Each environment has its own state key, `cicd-lab/dev/terraform.tfstate` and `cicd-lab/prod/terraform.tfstate`. A mistake in prod's state can't touch dev's.

### 4. Give each environment its own role

Replace `bootstrap/main.tf` and `bootstrap/outputs.tf`. `variables.tf` and `versions.tf` stay as they were.

```hcl
locals {
  repo         = var.github_repo
  oidc_host    = "token.actions.githubusercontent.com"
  environments = toset(["dev", "prod"])
  state_arn    = "arn:aws:s3:::${var.state_bucket}"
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
    sid     = "ReadLabBuckets"
    actions = ["s3:Get*", "s3:List*"]
    resources = flatten([
      for env in local.environments : ["arn:aws:s3:::cicd-lab-${env}-*", "arn:aws:s3:::cicd-lab-${env}-*/*"]
    ])
  }

  statement {
    sid       = "ReadCloudFront"
    actions   = ["cloudfront:Get*", "cloudfront:List*"]
    resources = ["*"]
  }

  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject"]
    resources = [for env in local.environments : "${local.state_arn}/cicd-lab/${env}/*"]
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
  for_each = local.environments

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
      values   = ["repo:${local.repo}:environment:${each.key}"]
    }
  }
}

data "aws_iam_policy_document" "apply" {
  for_each = local.environments

  statement {
    sid       = "ManageEnvironmentBucket"
    actions   = ["s3:*"]
    resources = ["arn:aws:s3:::cicd-lab-${each.key}-*", "arn:aws:s3:::cicd-lab-${each.key}-*/*"]
  }

  statement {
    sid       = "ManageCloudFront"
    actions   = ["cloudfront:*"]
    resources = ["*"]
  }

  statement {
    sid       = "ReadWriteEnvironmentState"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${local.state_arn}/cicd-lab/${each.key}/*"]
  }

  statement {
    sid       = "ListStateBucket"
    actions   = ["s3:ListBucket"]
    resources = [local.state_arn]
  }
}

resource "aws_iam_role" "apply" {
  for_each = local.environments

  name               = "cicd-lab-${each.key}-apply"
  description        = "Applies the ${each.key} environment. Assumed only by jobs that target the ${each.key} GitHub environment."
  assume_role_policy = data.aws_iam_policy_document.apply_trust[each.key].json
}

resource "aws_iam_role_policy" "apply" {
  for_each = local.environments

  name   = "apply"
  role   = aws_iam_role.apply[each.key].id
  policy = data.aws_iam_policy_document.apply[each.key].json
}
```

```hcl
output "plan_role_arn" {
  description = "Read-only role for pull request and main branch plans."
  value       = aws_iam_role.plan.arn
}

output "apply_role_arns" {
  description = "Apply role per environment."
  value       = { for env, role in aws_iam_role.apply : env => role.arn }
}
```

The shared plan role now reads both environments. The single `cicd-lab-apply` role is gone, replaced by `cicd-lab-dev-apply` and `cicd-lab-prod-apply`. Look at what changed in the trust policy: the `sub` is now `repo:OWNER/REPO:environment:dev` or `...:environment:prod`, not the `main` branch. The old role trusted any job on `main`. These trust only a job that cleared its environment's protection.

Apply it from your laptop, before you merge anything:

```bash
terraform -chdir=bootstrap init -backend-config="bucket=$STATE_BUCKET"
terraform -chdir=bootstrap apply \
  -var "github_repo=$OWNER/cicd-lab" -var "state_bucket=$STATE_BUCKET"
```

The plan should end with `Plan: 4 to add, 1 to change, 2 to destroy.` That's the two new apply roles and their policies, the plan role's policy widened to cover prod, and the old apply role and its policy removed. Until the pipeline change merges, the `main` workflow from lab 103 has no role to assume, so don't push to `main` in between.

### 5. Create the GitHub Environments

Environments are settings in GitHub, not files in the repo. The API makes them repeatable. First dev, restricted to `main` and with no reviewers:

```bash
gh api -X PUT "repos/$REPO/environments/dev" --input - <<'JSON'
{ "deployment_branch_policy": { "protected_branches": false, "custom_branch_policies": true } }
JSON
gh api -X POST "repos/$REPO/environments/dev/deployment-branch-policies" -f name=main -f type=branch
```

Then prod, with you as the required reviewer:

```bash
USER_ID=$(gh api user -q .id)

gh api -X PUT "repos/$REPO/environments/prod" --input - <<JSON
{
  "reviewers": [{ "type": "User", "id": $USER_ID }],
  "deployment_branch_policy": { "protected_branches": false, "custom_branch_policies": true }
}
JSON
gh api -X POST "repos/$REPO/environments/prod/deployment-branch-policies" -f name=main -f type=branch
```

You're a team of one, so you approve your own deployment. On a real team you'd list the people who own production, and turn on "prevent self-review" so the author of a change can't also approve its release. If the reviewer call fails with a message about reviewers not being available, the repository is private on a plan that doesn't include them. Make the repository public.

Now set each environment's role ARN. Both use the same variable name, `AWS_APPLY_ROLE_ARN`, with a different value, which is what lets one workflow serve both:

```bash
ROLES=$(terraform -chdir=bootstrap output -json apply_role_arns)
gh variable set AWS_APPLY_ROLE_ARN --env dev  --body "$(jq -r .dev  <<<"$ROLES")"
gh variable set AWS_APPLY_ROLE_ARN --env prod --body "$(jq -r .prod <<<"$ROLES")"
gh variable delete AWS_APPLY_ROLE_ARN
```

The last line removes the repository-level variable from lab 102, which pointed at the role you just destroyed. `TF_STATE_BUCKET` and `AWS_PLAN_ROLE_ARN` stay repository-level because every environment shares them.

### 6. Replace the workflow with a reusable one

Lab 103 had one workflow with a `plan` job and an `apply` job hard-wired to dev. Delete it and write four files. Two are reusable workflows holding the logic, parameterized by environment. Two are small callers.

```bash
git rm .github/workflows/terraform.yml
```

`_plan.yml` plans one environment. A leading `_` is a naming habit for files that are only called, never triggered directly.

```bash
cat > .github/workflows/_plan.yml <<'YAML'
name: plan

on:
  workflow_call:
    inputs:
      environment:
        description: Environment directory under envs/ to plan.
        type: string
        required: true
      save-plan:
        description: Upload the plan so a later job can apply it.
        type: boolean
        default: false

permissions:
  contents: read

env:
  AWS_REGION: us-east-1
  TF_IN_AUTOMATION: "true"
  TF_INPUT: "false"
  TF_STATE_BUCKET: ${{ vars.TF_STATE_BUCKET }}
  TF_VAR_git_sha: ${{ github.event.pull_request.head.sha || github.sha }}

jobs:
  plan:
    name: plan ${{ inputs.environment }}
    runs-on: ubuntu-latest
    timeout-minutes: 15
    permissions:
      contents: read
      id-token: write
    defaults:
      run:
        working-directory: envs/${{ inputs.environment }}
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
        env:
          ENVIRONMENT: ${{ inputs.environment }}
        run: |
          {
            echo "### Terraform plan: ${ENVIRONMENT}"
            echo '```text'
            terraform show -no-color tfplan
            echo '```'
          } >> "${GITHUB_STEP_SUMMARY}"

      - name: Save plan
        if: inputs.save-plan
        uses: actions/upload-artifact@v7
        with:
          name: tfplan-${{ inputs.environment }}
          path: envs/${{ inputs.environment }}/tfplan
          retention-days: 3
          if-no-files-found: error
YAML
```

`_apply.yml` applies one environment. This is where the environment is declared.

```bash
cat > .github/workflows/_apply.yml <<'YAML'
name: apply

on:
  workflow_call:
    inputs:
      environment:
        description: GitHub environment and envs/ directory to apply.
        type: string
        required: true

permissions:
  contents: read

env:
  AWS_REGION: us-east-1
  TF_IN_AUTOMATION: "true"
  TF_INPUT: "false"
  TF_STATE_BUCKET: ${{ vars.TF_STATE_BUCKET }}

jobs:
  apply:
    name: apply ${{ inputs.environment }}
    runs-on: ubuntu-latest
    timeout-minutes: 30
    environment: ${{ inputs.environment }}
    concurrency:
      group: terraform-apply-${{ inputs.environment }}
      cancel-in-progress: false
    permissions:
      contents: read
      id-token: write
    defaults:
      run:
        working-directory: envs/${{ inputs.environment }}
    steps:
      - uses: actions/checkout@v7

      - uses: hashicorp/setup-terraform@v4
        with:
          terraform_version: "1.17.3"
          terraform_wrapper: false

      - uses: actions/download-artifact@v8
        with:
          name: tfplan-${{ inputs.environment }}
          path: envs/${{ inputs.environment }}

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

`plan.yml` runs on pull requests. A matrix calls the reusable plan once for each environment, so a reviewer sees both plans before merging.

```bash
cat > .github/workflows/plan.yml <<'YAML'
name: plan

on:
  pull_request:

permissions:
  contents: read

concurrency:
  group: plan-${{ github.head_ref }}
  cancel-in-progress: true

jobs:
  plan:
    strategy:
      fail-fast: false
      matrix:
        environment: [dev, prod]
    uses: ./.github/workflows/_plan.yml
    with:
      environment: ${{ matrix.environment }}
    permissions:
      contents: read
      id-token: write
YAML
```

`deploy.yml` runs on push to `main` and is the promotion itself.

```bash
cat > .github/workflows/deploy.yml <<'YAML'
name: deploy

on:
  push:
    branches: [main]

permissions:
  contents: read

jobs:
  plan-dev:
    uses: ./.github/workflows/_plan.yml
    with:
      environment: dev
      save-plan: true
    permissions:
      contents: read
      id-token: write

  apply-dev:
    needs: plan-dev
    uses: ./.github/workflows/_apply.yml
    with:
      environment: dev
    permissions:
      contents: read
      id-token: write

  plan-prod:
    needs: apply-dev
    uses: ./.github/workflows/_plan.yml
    with:
      environment: prod
      save-plan: true
    permissions:
      contents: read
      id-token: write

  apply-prod:
    needs: plan-prod
    uses: ./.github/workflows/_apply.yml
    with:
      environment: prod
    permissions:
      contents: read
      id-token: write
YAML
```

Here's what to take from those four files.

Both environments run the same two reusable workflows. The only thing that differs is the `environment` input. Fix a bug in the apply logic once and both environments get the fix. This is the "one definition" property: if dev and prod have separate copies of a workflow, they drift, and prod is where you find out.

In `_apply.yml`, `environment: ${{ inputs.environment }}` does three things. It makes the job wait for that environment's reviewers before it starts. It makes `vars.AWS_APPLY_ROLE_ARN` resolve to the environment's value. And it makes the OIDC token's subject `repo:OWNER/REPO:environment:NAME`. Remove that line and the job runs as `ref:refs/heads/main`, which neither apply role trusts, and the credentials step fails. The job can't skip the gate by forgetting it.

`deploy.yml` is a chain. `plan-dev` produces a plan, `apply-dev` applies it, and only then does `plan-prod` start, so the prod plan is computed after dev succeeded and is the one a reviewer reads. `apply-prod` then stops at the environment gate. If dev fails, nothing downstream runs.

Every job checks out `github.sha`, the commit that triggered the run. If another pull request merges while prod is waiting for approval, this run still applies its own commit, not the new `main`. That's the promotion guarantee. The commit that was proven in dev is the commit that ships.

The plan file for each environment is stored with `retention-days: 3`. A reviewer who comes back after the weekend can still approve. If approval takes longer, the apply job can't find the artifact and fails, and you re-run the workflow for a fresh plan. A plan that old shouldn't be trusted anyway.

Callers must grant `id-token: write` themselves. A called workflow can narrow the permissions it inherits but never widen them. Leave it off the caller and the reusable workflow's jobs ask for something they aren't allowed to have.

The `apply` job also has its own `concurrency` group per environment, with `cancel-in-progress: false`, so two applies to the same environment queue instead of racing.

### 7. Fix the required checks

The `plan` check from lab 103 no longer exists, and a required check that never reports blocks the merge forever. Drop it for now:

```bash
gh api -X PUT "repos/$REPO/branches/main/protection" --input - <<'JSON'
{
  "required_status_checks": { "strict": true, "contexts": ["checks"] },
  "enforce_admins": true,
  "required_pull_request_reviews": { "required_approving_review_count": 0 },
  "required_linear_history": true,
  "restrictions": null
}
JSON
```

### 8. Open the pull request and read two plans

```bash
git add .
git commit -m "Add prod environment and promotion pipeline"
git push -u origin add-prod
gh pr create --fill
gh pr checks --watch
```

`gh pr checks` lists the new plan jobs by their full names, one for dev and one for prod. Copy those exact names, add them to `contexts` in the protection call from step 7, and run it again once this pull request merges. Matching them by hand is the only reliable way, because the names are built from the caller and called workflow.

Open the run summaries. The dev plan should show one addition, the new `deployed.json` object. The prod plan should show every resource as an addition, since prod doesn't exist yet. Read the prod plan as a reviewer. Is anything in it named dev? Does the bucket name end in `-prod-` and your account ID? A wrong environment name here is the kind of mistake the plan exists to catch.

### 9. Merge, and promote

```bash
gh pr merge --squash --delete-branch
gh run watch
```

Choose the `deploy` run. `plan-dev` and `apply-dev` complete on their own. Then `plan-prod` runs, and `apply-prod` stops with a status of waiting. Nothing has changed in prod yet.

Read the prod plan on the run's summary page (`gh run view --web`), then approve. In the web UI that's the Review deployments button on the run page. From the CLI:

```bash
RUN_ID=$(gh run list --workflow deploy.yml --limit 1 --json databaseId -q '.[0].databaseId')
ENV_ID=$(gh api "repos/$REPO/actions/runs/$RUN_ID/pending_deployments" -q '.[0].environment.id')

gh api -X POST "repos/$REPO/actions/runs/$RUN_ID/pending_deployments" \
  -F "environment_ids[]=$ENV_ID" -f state=approved -f comment="Reviewed the prod plan"
```

If you merge two changes in a row, you can end up with two runs waiting. Approve the newest and reject the older one: the newest run contains everything the older one did. Rejecting is the same call with `-f state=rejected`.

When the apply finishes, the log ends with an `Apply complete!` line. CloudFront can take several minutes the first time.

### 10. Prove both environments run the same commit

```bash
for env in dev prod; do
  terraform -chdir=envs/$env init -input=false -backend-config="bucket=$STATE_BUCKET" >/dev/null
  url=$(terraform -chdir=envs/$env output -raw url)
  echo "$env: $(curl -s "$url/deployed.json")"
done

git fetch origin && git rev-parse origin/main
```

Both lines print an object with the same `git_sha`, and the last command prints that same SHA, as long as nothing has merged since. Only `environment` differs. One commit, two environments, nothing rebuilt in between.

### 11. See the gate refuse a branch

The environment's branch policy only allows `main`. Prove it. On a throwaway branch, add a workflow that tries to use prod:

```bash
git switch -c probe
cat > .github/workflows/probe.yml <<'YAML'
name: probe

on: workflow_dispatch

permissions:
  contents: read
  id-token: write

jobs:
  probe:
    runs-on: ubuntu-latest
    environment: prod
    steps:
      - run: echo "should never get here"
YAML
git add . && git commit -m "Probe the prod gate" && git push -u origin probe
gh workflow run probe.yml --ref probe
gh run watch
```

The run is rejected before any step runs, with a message saying the branch isn't allowed to deploy to `prod` because of the environment's protection rules. There was no approval to deny and no AWS call to refuse. The branch policy stopped it first. Clean up:

```bash
git switch main
git push origin --delete probe
git branch -D probe
```

## Verify

```bash
gh api "repos/$REPO/environments/prod" -q '.protection_rules[].type'
aws iam get-role --role-name cicd-lab-prod-apply \
  --query 'Role.AssumeRolePolicyDocument.Statement[0].Condition.StringEquals'
```

The first prints `required_reviewers` and `branch_policy`. The second prints the `aud` condition and a `sub` of `repo:<you>/cicd-lab:environment:prod`. Together with step 10's matching SHAs, that's the whole lab: a gate on who and from where, an AWS role that only the gate can reach, and one commit in both places.

## Cleanup

Keep both environments if you're continuing to lab 105. To remove them, from your laptop:

```bash
terraform -chdir=envs/prod destroy
terraform -chdir=envs/dev destroy
```

The pipeline's roles stay until you tear down the bootstrap stack at the end of lab 105.

## Going further

- Add a wait timer to prod so it can't be approved for ten minutes after dev finishes. It's an environment setting with `wait_timer`.
- Move prod to a second AWS account. The workflow barely changes: a different role ARN in the `prod` environment variable. The plan role needs a counterpart in that account. This is how real organizations separate environments, and it removes the shared-account shortcuts called out in lab 103.
- Add a smoke test job between `apply-dev` and `plan-prod` that fetches `deployed.json` and fails the promotion if the SHA is wrong.
