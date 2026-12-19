# CICD-101: First pipeline

You'll write a GitHub Actions workflow that checks every Terraform change before it can reach `main`, then lock `main` so the only way in is a pull request that passes those checks. Every later lab in this track builds on that gate.

## Objectives

- Run `terraform fmt -check`, `terraform validate` and `tflint` on every pull request
- Read a failed run and find the line that failed
- Require passing checks and a pull request before anything lands on `main`
- Work in short-lived branches off `main`

## Prerequisites

- [Prerequisites](../getting-started/prerequisites.md), including the GitHub CLI signed in (`gh auth status`)
- [tflint](https://github.com/terraform-linters/tflint#installation) installed locally (`tflint --version`)
- Code: [`labs/cicd/cicd-101-first-pipeline`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/cicd/cicd-101-first-pipeline)

The Terraform in this lab is the same small static site the other tracks build: a private S3 bucket behind CloudFront with Origin Access Control. The Terraform track (tf-101 onward) teaches how to write it. Here you only need it as something to lint, so you'll copy it rather than write it.

## Cost

Nothing. This lab creates no AWS resources, and the workflow runs on GitHub-hosted runners, which are free for public repositories.

Use a public repository for the whole track. Branch protection, required reviewers on environments and rulesets are free on public repos, and on private repos they need a paid GitHub plan. The labs contain no secrets, so public is fine.

## Steps

### 1. Create your own repository

The labs run in a repo you own, not in a fork of this one. Workflow files under `.github/workflows` in this repo would run here, so the lab directories keep them out of the way.

```bash
gh repo create cicd-lab --public --clone
cd cicd-lab
```

### 2. Copy in the Terraform and the site

Set `LAB` to the lab directory in your clone of this repo, then copy the pieces you're linting. You'll write the workflow yourself in a minute, so leave `.github` behind.

```bash
LAB=~/code/cloud-engineering-guides/labs/cicd/cicd-101-first-pipeline
cp -R "$LAB/modules" "$LAB/envs" "$LAB/website" "$LAB/.gitignore" .
```

You now have this layout:

```text
modules/site/     S3 bucket, CloudFront distribution, Origin Access Control, bucket policy
envs/dev/         the dev environment: provider, backend, and a call to the site module
website/          the two HTML files the site serves
```

`envs/dev` is a root module. It carries its own S3 backend block with a state key, `cicd-lab/dev/terraform.tfstate`, and no bucket name, because the bucket is passed in at `terraform init` time. You won't run `init` against it until cicd-103.

### 3. Configure tflint

tflint reads `.tflint.hcl` from the repo root. The built-in `terraform` ruleset catches things `validate` accepts, like unused variables and missing version constraints.

```bash
cat > .tflint.hcl <<'HCL'
plugin "terraform" {
  enabled = true
  preset  = "recommended"
}
HCL
```

Run the checks once locally so you know they pass before the pipeline sees them:

```bash
terraform fmt -check -recursive
terraform -chdir=envs/dev init -backend=false
terraform -chdir=envs/dev validate
tflint --recursive
```

`-backend=false` skips the S3 backend. `validate` only needs the provider schema, not state or credentials, which is why a pull request check doesn't need to log in to AWS.

### 4. Write the workflow

```bash
mkdir -p .github/workflows
cat > .github/workflows/lint.yml <<'YAML'
name: lint

on:
  pull_request:

permissions:
  contents: read

concurrency:
  group: lint-${{ github.ref }}
  cancel-in-progress: true

jobs:
  checks:
    runs-on: ubuntu-latest
    timeout-minutes: 10
    steps:
      - uses: actions/checkout@v7

      - uses: hashicorp/setup-terraform@v4
        with:
          terraform_version: "1.17.3"
          terraform_wrapper: false

      - uses: terraform-linters/setup-tflint@v6
        with:
          tflint_version: v0.66.0

      - name: Format
        run: terraform fmt -check -recursive -diff

      - name: Validate
        run: |
          mapfile -t dirs < <(find . -name '*.tf' -not -path '*/.terraform/*' -exec dirname {} \; | sort -u)
          for dir in "${dirs[@]}"; do
            echo "::group::validate ${dir}"
            terraform -chdir="${dir}" init -backend=false -input=false
            terraform -chdir="${dir}" validate
            echo "::endgroup::"
          done

      - name: Lint
        run: tflint --recursive
YAML
```

A few choices in there are worth knowing, because you'll reuse them in every workflow after this one.

`on: pull_request` runs the checks against the merge result of the proposed change, before it lands. A `push` trigger on `main` would tell you something broke after it already shipped.

`permissions: contents: read` shrinks the job's `GITHUB_TOKEN` to read-only. Without it the token gets whatever default your repo setting grants, which is often write. Set the minimum at the top of every workflow and widen it per job only when a job needs more.

The `concurrency` block cancels the previous run on the same branch when you push again, so a fast fixup doesn't queue behind a stale run. `timeout-minutes` stops a hung job from burning minutes for six hours.

`terraform_wrapper: false` turns off the `setup-terraform` wrapper script, which rewrites stdout and breaks anything that parses Terraform's output. The find-and-loop in the Validate step validates every directory with `.tf` files, so new modules and environments are covered without editing the workflow.

The job is named `checks` with no `name:` override. That name is what you'll require in branch protection.

### 5. Keep the actions current

Add a Dependabot config so action and provider updates arrive as pull requests that your new checks gate:

```bash
cat > .github/dependabot.yml <<'YAML'
version: 2
updates:
  - package-ecosystem: github-actions
    directory: /
    schedule:
      interval: weekly
  - package-ecosystem: terraform
    directories:
      - /bootstrap
      - /envs/*
      - /modules/*
    schedule:
      interval: weekly
YAML
```

### 6. Commit to main once

Branch protection isn't on yet, so this is the last time you push straight to `main`.

```bash
git add .
git commit -m "Add site Terraform and lint workflow"
git push -u origin main
```

### 7. Break something on a branch

Create a short-lived branch and make two mistakes: a badly formatted line in the provider block, and a variable that nothing uses.

```bash
git switch -c break-things

sed -i.bak 's/^  region = var.region/  region    =    var.region/' envs/dev/main.tf
rm envs/dev/main.tf.bak

cat >> envs/dev/variables.tf <<'HCL'

variable "owner" {
  type = string
  default = "me"
}
HCL

git commit -am "Add owner variable"
git push -u origin break-things
gh pr create --fill
```

### 8. Read the failed run

Give the check a minute, then watch it:

```bash
gh pr checks --watch
```

`checks` fails. Find out why without opening a browser:

```bash
gh run list --branch break-things --limit 3
gh run view <run-id> --log-failed
```

Replace `<run-id>` with the ID from the first command. In the log, work backward from the bottom. The last line says `Process completed with exit code 3`. Above it is the step name, `Format`, and a unified diff: lines starting with `-` are what's in your file, lines starting with `+` are what `terraform fmt` wants. Exit code 3 is how `terraform fmt -check` says "files need formatting". The steps after a failed step don't run, so you haven't seen the tflint problem yet.

Fix the formatting the way you would locally:

```bash
terraform fmt -recursive
git commit -am "Format Terraform"
git push
gh pr checks --watch
```

Now `checks` fails again, this time in the `Lint` step with exit code 2 and a warning shaped like this:

```text
Warning: [Fixable] variable "owner" is declared but not used (terraform_unused_declarations)

  on envs/dev/variables.tf line 7:
   7: variable "owner" {
```

The message names the rule, the file and the line. Open `envs/dev/variables.tf`, delete the `owner` block, then push and wait for green:

```bash
git commit -am "Remove unused owner variable"
git push
gh pr checks --watch
```

Locally, `tflint --recursive` and `terraform fmt -check -recursive` give you the same answer in a second. Run them before every push. The pipeline is the backstop, not the first line of feedback.

### 9. Protect main

A check that doesn't block merging is a suggestion. Require it, and require a pull request, with one API call. Set `OWNER` to your GitHub username first.

```bash
OWNER=$(gh api user -q .login)

gh api -X PUT "repos/$OWNER/cicd-lab/branches/main/protection" --input - <<'JSON'
{
  "required_status_checks": { "strict": true, "contexts": ["checks"] },
  "enforce_admins": true,
  "required_pull_request_reviews": { "required_approving_review_count": 0 },
  "required_linear_history": true,
  "restrictions": null
}
JSON
```

What that says: a pull request is required; the `checks` job must pass; the branch must be up to date with `main` before merging (`strict`); nobody, including you as admin, can skip it (`enforce_admins`); history stays linear. The approving review count is 0 because you're working alone. On a team you'd raise it to 1, which makes a second person read every change.

You can set the same thing in the UI under Settings, Branches, or as a ruleset under Settings, Rules. Rulesets are the newer mechanism and can cover many branches and tags at once, but the API above is one command you can paste.

Don't use a `paths:` filter on the workflow's trigger while the check is required. If a pull request touches no matching path, the workflow never runs, the required check never reports, and the merge button waits forever.

### 10. Merge through the pull request

```bash
gh pr merge --squash --delete-branch
git switch main
git pull
```

Now try to push to `main` directly:

```bash
git commit --allow-empty -m "Skip the line"
git push
```

GitHub rejects it with a line shaped like `remote: error: GH006: Protected branch update failed for refs/heads/main`. Throw the commit away:

```bash
git reset --hard origin/main
```

### 11. Work in short-lived branches

Trunk-based development means `main` is the one long-lived branch and everything else lives for hours, not weeks. The loop for every change from here on:

```bash
git switch main && git pull
git switch -c small-change
# edit, then run fmt and tflint locally
git commit -am "Describe the change"
git push -u origin small-change
gh pr create --fill
gh pr merge --squash --delete-branch --auto
```

`--auto` merges the pull request the moment the required checks pass. It needs auto-merge enabled once: `gh repo edit --enable-auto-merge`.

The habits that make this work are small pull requests, merging the same day, and keeping `main` deployable at all times. A branch that lives for three weeks is a merge conflict and a surprise release waiting to happen. When a change is too big to land in a day, you split it into steps that are each safe to ship, and hide unfinished behavior behind a variable or flag rather than a branch.

## Verify

```bash
OWNER=$(gh api user -q .login)
gh api "repos/$OWNER/cicd-lab/branches/main/protection" -q '.required_status_checks.contexts'
gh pr list --state merged --limit 1
```

The first command prints `["checks"]`. The second shows your merged pull request. A direct `git push` to `main` is rejected, as in step 10.

## Pinning actions to a commit SHA

The workflows in this track pin actions to major version tags, such as `actions/checkout@v7`. That reads well, but a tag is a pointer the owner can move. If an action's repository or a maintainer's account is compromised, the attacker can repoint `v7` at malicious code, and your next run executes it with your job's token and any cloud credentials the job has. This happened in March 2025 to `tj-actions/changed-files`: version tags were moved to a commit that printed secrets from runner memory into public build logs.

A full 40-character commit SHA can't be moved. Pinning to one means you only run code you've seen, and an update is a pull request you review:

```yaml
- uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
```

Find the SHA for a tag with `git ls-remote`. If it prints two lines, the one ending in `^{}` is the commit:

```bash
git ls-remote --tags https://github.com/actions/checkout 'v7.0.1*'
```

The cost is readability and upkeep. The Dependabot file from step 5 already covers the upkeep: it opens pull requests that bump SHA-pinned actions and keeps the version comment in sync. Third-party actions are the ones that most need the stronger pin. GitHub-owned `actions/*` and cloud-vendor actions are a lower risk, and this track keeps the readable tags for that reason. GitHub also has a policy setting under Settings, Actions, General that can require full-length SHAs for every action, which is how a team enforces it.

## Cleanup

Keep the repository. Labs 102 through 105 build on it, and it costs nothing. When you finish the track, delete it:

```bash
gh auth refresh -s delete_repo
gh repo delete "$OWNER/cicd-lab" --yes
```

## Going further

- Add `tflint --init` and the AWS ruleset (`tflint-ruleset-aws`) to catch invalid instance types and similar errors that `validate` can't see.
- Add `trivy config .` as a step to scan the Terraform for misconfigurations.
- Turn on a tag ruleset so that only maintainers can create release tags. You'll need that in cicd-105.
