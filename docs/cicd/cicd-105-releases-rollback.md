# CICD-105: Releases and rollback

You'll ship the site's content as a versioned release, deploy it through the dev-to-prod gate from lab 104, and roll it back without rebuilding anything. Then you'll roll back an infrastructure change the only way Terraform allows: by shipping a new commit.

## Objectives

- Cut tag-based releases with semantic versions
- Package the site content once and deploy those exact bytes to every environment
- Roll back content by redeploying an older release
- Roll back infrastructure by reverting the commit and letting the pipeline apply it
- Judge when blue/green and canary deployments are worth their cost

## Prerequisites

- [CICD-104: Environment promotion](./cicd-104-environment-promotion.md), finished and working, with both environments deployed
- Code: [`labs/cicd/cicd-105-releases-rollback`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/cicd/cicd-105-releases-rollback)

## Cost

Under $0.01 more than lab 104. Release bundles are a few kilobytes, and GitHub release assets don't count against Actions storage. Nothing here bills by the hour.

## Two kinds of change, two paths

Infrastructure and content change at different speeds and carry different risks. A bucket policy change is rare and can lock you out of your own site, so it goes through Terraform's plan and review. A copy edit happens daily and can't break anything but one page, so making it wait for a Terraform plan is friction without protection.

So from here on, Terraform owns the bucket and the distribution, and releases own what's inside the bucket. That split also removes a conflict: if Terraform manages the objects and a deploy step syncs them, each undoes the other's work on its next run. One writer per object.

A release is a Git tag named `vMAJOR.MINOR.PATCH`. For a site, a workable reading of semantic versioning is: patch for fixes to existing content, minor for new pages or sections, major for anything that changes URLs and could break links people hold. The number isn't magic. What matters is that a tag names one exact, immutable bundle, so "what's in prod?" has a one-word answer and "go back" means "deploy that word again".

## Steps

These commands use `STATE_BUCKET` from lab 102. If you opened a new terminal, set it and the repository name again:

```bash
STATE_BUCKET="cicd-lab-tfstate-$(aws sts get-caller-identity --query Account --output text)"
OWNER=$(gh api user -q .login)
REPO="$OWNER/cicd-lab"
```

### 1. Take the content out of Terraform

Start a branch.

```bash
git switch main && git pull
git switch -c release-flow
```

In `modules/site/main.tf`, delete the `aws_s3_object` resources, `content` and `deployed`, and shrink `locals` to the bucket name:

```hcl
locals {
  bucket_name = "cicd-lab-${var.environment}-${data.aws_caller_identity.current.account_id}"
}
```

Replace `modules/site/variables.tf`. The module only needs the environment now:

```hcl
variable "environment" {
  type        = string
  description = "Environment name, used in resource names. Example: dev"
}
```

Replace `envs/dev/main.tf` and `envs/dev/variables.tf`:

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
}
```

```hcl
variable "region" {
  type        = string
  description = "AWS region for the environment."
  default     = "us-east-1"
}
```

Rebuild prod from dev the same way you did in lab 104, and stop the plan job from passing a variable that no longer exists:

```bash
cp envs/dev/main.tf envs/dev/variables.tf envs/prod/
sed -i.bak 's/"dev"/"prod"/' envs/prod/main.tf
rm envs/prod/*.bak
sed -i.bak '/TF_VAR_git_sha/d' .github/workflows/_plan.yml
rm .github/workflows/_plan.yml.bak
```

Last, a content-only change shouldn't ask for a production approval. Rename the infrastructure workflow and limit it to changes that affect infrastructure:

```bash
git mv .github/workflows/deploy.yml .github/workflows/infra.yml
sed -i.bak 's/^name: deploy$/name: infra/' .github/workflows/infra.yml
rm .github/workflows/infra.yml.bak
```

Then edit the `on:` block of `.github/workflows/infra.yml` so it reads:

```yaml
on:
  push:
    branches: [main]
    paths:
      - envs/**
      - modules/**
      - .github/workflows/infra.yml
      - .github/workflows/_plan.yml
      - .github/workflows/_apply.yml
```

A `paths` filter on a push trigger is safe. It would be a trap on a trigger that feeds a required check, as lab 101 explained, but nothing requires this workflow.

### 2. Write the release workflows

Three files. `_site.yml` is the reusable piece: given an environment and a tag, it downloads that release's bundle and syncs it to the environment's bucket.

```bash
cat > .github/workflows/_site.yml <<'YAML'
name: site

on:
  workflow_call:
    inputs:
      environment:
        description: GitHub environment to deploy to.
        type: string
        required: true
      tag:
        description: Release tag whose site bundle to deploy.
        type: string
        required: true

permissions:
  contents: read

env:
  AWS_REGION: us-east-1

jobs:
  sync:
    name: sync ${{ inputs.environment }}
    runs-on: ubuntu-latest
    timeout-minutes: 10
    environment: ${{ inputs.environment }}
    concurrency:
      group: site-${{ inputs.environment }}
      cancel-in-progress: false
    permissions:
      contents: read
      id-token: write
    steps:
      - uses: aws-actions/configure-aws-credentials@v6
        with:
          role-to-assume: ${{ vars.AWS_APPLY_ROLE_ARN }}
          aws-region: ${{ env.AWS_REGION }}

      - name: Download the release bundle
        env:
          GH_TOKEN: ${{ github.token }}
          TAG: ${{ inputs.tag }}
        run: |
          [[ "${TAG}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "Not a release tag: ${TAG}"; exit 1; }
          gh release download "${TAG}" --repo "${GITHUB_REPOSITORY}" --pattern 'site-*.tgz' --dir bundle
          mkdir site
          tar -xzf "bundle/site-${TAG}.tgz" -C site

      - name: Sync to the environment bucket
        env:
          ENVIRONMENT: ${{ inputs.environment }}
        run: |
          account="$(aws sts get-caller-identity --query Account --output text)"
          aws s3 sync site "s3://cicd-lab-${ENVIRONMENT}-${account}/" --delete
YAML
```

`release.yml` fires when you push a version tag. It packages the site, publishes the release, then deploys to dev and prod using the reusable workflow.

```bash
cat > .github/workflows/release.yml <<'YAML'
name: release

on:
  push:
    tags: ["v[0-9]+.[0-9]+.[0-9]+"]

permissions:
  contents: read

jobs:
  package:
    runs-on: ubuntu-latest
    timeout-minutes: 10
    permissions:
      contents: write
    steps:
      - uses: actions/checkout@v7

      - name: Package the site
        env:
          VERSION: ${{ github.ref_name }}
        run: |
          mkdir dist
          cp -R website/. dist/
          printf '{"version":"%s","git_sha":"%s"}\n' "${VERSION}" "${GITHUB_SHA}" > dist/version.json
          tar -czf "site-${VERSION}.tgz" -C dist .

      - name: Publish the release
        env:
          GH_TOKEN: ${{ github.token }}
          VERSION: ${{ github.ref_name }}
        run: gh release create "${VERSION}" "site-${VERSION}.tgz" --title "${VERSION}" --generate-notes

  dev:
    needs: package
    uses: ./.github/workflows/_site.yml
    with:
      environment: dev
      tag: ${{ github.ref_name }}
    permissions:
      contents: read
      id-token: write

  prod:
    needs: dev
    uses: ./.github/workflows/_site.yml
    with:
      environment: prod
      tag: ${{ github.ref_name }}
    permissions:
      contents: read
      id-token: write
YAML
```

`deploy-site.yml` deploys any existing release by hand. It's the rollback button.

```bash
cat > .github/workflows/deploy-site.yml <<'YAML'
name: deploy-site

on:
  workflow_dispatch:
    inputs:
      tag:
        description: Release tag to deploy. Use an older tag to roll back.
        type: string
        required: true

permissions:
  contents: read

jobs:
  dev:
    uses: ./.github/workflows/_site.yml
    with:
      environment: dev
      tag: ${{ inputs.tag }}
    permissions:
      contents: read
      id-token: write

  prod:
    needs: dev
    uses: ./.github/workflows/_site.yml
    with:
      environment: prod
      tag: ${{ inputs.tag }}
    permissions:
      contents: read
      id-token: write
YAML
```

A few details are worth slowing down for.

The bundle is built once, in `package`, and everything after that downloads the attached asset. Dev and prod receive identical bytes. The bundle also carries a `version.json` stamped with the tag and commit, so any environment can tell you what it's running. Nothing is rebuilt for prod, and nothing is rebuilt for a rollback.

The `package` job is the only place in the track that has `contents: write`, because creating a release needs it. Every other job reads. `gh release create` ships on the runner already, so there's no third-party action to trust with that token.

The tag input reaches the shell through an environment variable and is checked against a strict pattern before use. A workflow input is attacker-controllable text on any repository where someone else can trigger it. Splicing it directly into a `run:` script is how shell injection happens in Actions. The same habit applies to branch names and pull request titles.

The sync derives the bucket name from the environment and your account ID, matching the naming in the Terraform module, so no extra variable is needed. `--delete` removes anything in the bucket that isn't in the release, which is what makes a rollback a true restore and not an overlay.

There's no CloudFront invalidation here because the distribution uses the managed `CachingDisabled` policy, so changes show at once. If you switch to a caching policy, add `aws cloudfront create-invalidation` after the sync. The apply roles already allow it.

### 3. Let environments deploy from tags

Lab 104 limited both environments to the `main` branch. A release runs from a tag ref, so the branch policy would block it. Add a tag pattern to each environment:

```bash
for env in dev prod; do
  gh api -X POST "repos/$REPO/environments/$env/deployment-branch-policies" \
    -f 'name=v*' -f type=tag
done
```

The OIDC trust doesn't change. A job that targets an environment sends the environment subject whatever ref started it.

### 4. Protect the tags

A release tag is only useful if it can't move. If someone can delete `v1.0.0` and recreate it on a different commit, "deploy v1.0.0" stops meaning anything. A tag ruleset blocks that:

```bash
gh api -X POST "repos/$REPO/rulesets" --input - <<'JSON'
{
  "name": "protect-release-tags",
  "target": "tag",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["refs/tags/v*"], "exclude": [] } },
  "rules": [{ "type": "deletion" }, { "type": "update" }]
}
JSON
```

The ruleset doesn't block creating tags, so you can still release. If the API rejects the body, make the same rule under Settings, Rules, Rulesets in the UI.

### 5. Ship the infrastructure change

```bash
git add .
git commit -m "Move site content to versioned releases"
git push -u origin release-flow
gh pr create --fill
gh pr checks --watch
```

Read both plans. Each shows `Plan: 0 to add, 0 to change, 3 to destroy.`, the three objects Terraform stops managing. Notice that Terraform destroys them, so the site returns an error until you ship a release. That's the honest cost of handing over ownership, and it's why this happens in dev and prod behind an approval and not by surprise. Merge, then approve prod:

```bash
gh pr merge --squash --delete-branch
gh run watch
```

Use the approval call from lab 104 for the `prod` pause. The `infra` workflow runs, because the change touched `envs/` and `modules/`.

### 6. Cut the first release

```bash
git switch main && git pull
git tag -a v1.0.0 -m "First release"
git push origin v1.0.0
gh run watch
```

An annotated tag (`-a`) records who made it and when. The `release` workflow packages the site, creates the GitHub release, deploys to dev, and stops for approval before prod. Approve it the same way as before:

```bash
RUN_ID=$(gh run list --workflow release.yml --limit 1 --json databaseId -q '.[0].databaseId')
ENV_ID=$(gh api "repos/$REPO/actions/runs/$RUN_ID/pending_deployments" -q '.[0].environment.id')
gh api -X POST "repos/$REPO/actions/runs/$RUN_ID/pending_deployments" \
  -F "environment_ids[]=$ENV_ID" -f state=approved -f comment="Release looks right"
```

Check the release and the sites:

```bash
gh release view v1.0.0
for env in dev prod; do
  terraform -chdir=envs/$env init -input=false -backend-config="bucket=$STATE_BUCKET" >/dev/null
  url=$(terraform -chdir=envs/$env output -raw url)
  echo "$env: $(curl -s "$url/version.json")"
done
```

The release lists one asset, `site-v1.0.0.tgz`. Both sites print `{"version":"v1.0.0","git_sha":"..."}` with the same SHA.

### 7. Ship a second release

```bash
git switch -c homepage-copy
sed -i.bak 's/You deployed this page with Terraform./Release 1.1.0 is live./' website/index.html
rm website/index.html.bak
git commit -am "Update homepage copy"
git push -u origin homepage-copy
gh pr create --fill
gh pr checks --watch
gh pr merge --squash --delete-branch
```

The merge does not start the `infra` workflow, because no infrastructure file changed. No approval is requested. Tag and release:

```bash
git switch main && git pull
git tag -a v1.1.0 -m "Homepage copy"
git push origin v1.1.0
```

Approve prod as before. Confirm with `curl -s "$url"` and `curl -s "$url/version.json"`.

### 8. Ship a bad release, then roll it back

Break the page on purpose and release it:

```bash
git switch -c bad-change
sed -i.bak 's/Release 1.1.0 is live./Oops./' website/index.html
rm website/index.html.bak
git commit -am "Break the homepage"
git push -u origin bad-change
gh pr create --fill
gh pr checks --watch
gh pr merge --squash --delete-branch
git switch main && git pull
git tag -a v1.2.0 -m "A mistake"
git push origin v1.2.0
```

Let it reach dev, and open the dev URL. You see "Oops". Approve prod too, so the mistake is live and you have something real to undo. Now roll back. Rolling back content means redeploying a release you already know is good:

```bash
gh workflow run deploy-site.yml -f tag=v1.1.0
gh run watch
```

Dev syncs, then prod waits. Approve it. When it finishes, `version.json` on both environments says `v1.1.0` again, and `--delete` has removed anything that only `v1.2.0` had. Nothing was rebuilt and no code was touched, so the rollback is fast and boring, which is what you want at the worst moment.

Two rules for what comes next. Don't delete the `v1.2.0` release and tag and reuse the name, because anything that cached or recorded it now disagrees with you. Leave it, mark it so nobody deploys it (`gh release edit v1.2.0 --prerelease`), and fix forward as `v1.2.1`.

### 9. Roll back infrastructure

Terraform has no undo. The state describes what exists now. The code describes what you want. Rollback is changing the code back and applying again, which makes it the same pipeline and the same review as any other change, with a commit in the history that says what happened and when.

Make a change that's wrong but reversible: point the distribution's default root object at a file that doesn't exist.

```bash
git switch -c bad-infra
sed -i.bak 's/default_root_object = "index.html"/default_root_object = "index.htm"/' modules/site/main.tf
rm modules/site/main.tf.bak
git commit -am "Change the root object"
git push -u origin bad-infra
gh pr create --fill
gh pr checks --watch
gh pr merge --squash --delete-branch
```

The plans should each show one update in place, `default_root_object = "index.html" -> "index.htm"`. A reviewer who reads them carefully would stop here. Pretend you didn't. Let the `infra` run apply to dev, then reject the prod approval:

```bash
RUN_ID=$(gh run list --workflow infra.yml --limit 1 --json databaseId -q '.[0].databaseId')
ENV_ID=$(gh api "repos/$REPO/actions/runs/$RUN_ID/pending_deployments" -q '.[0].environment.id')
gh api -X POST "repos/$REPO/actions/runs/$RUN_ID/pending_deployments" \
  -F "environment_ids[]=$ENV_ID" -f state=rejected -f comment="Wrong root object"
```

Dev's root URL is now broken, which a `curl -s -o /dev/null -w '%{http_code}\n' "$url"` shows as an error status, and prod is untouched. That's the gate earning its keep. Now revert:

```bash
git switch main && git pull
git switch -c revert-root-object
git revert --no-edit HEAD
git push -u origin revert-root-object
gh pr create --fill
gh pr checks --watch
gh pr merge --squash --delete-branch
```

The dev plan shows the change reversed (`"index.htm" -> "index.html"`). The prod plan shows no changes, because prod never left the original state. Approve or reject prod. Both leave it correct.

Reverting restores configuration, not data. A revert can't bring back a database you destroyed, an object that wasn't versioned, or a resource that was replaced and got a new ID. Rolling back an old pipeline run doesn't work either: its plan is stale and Terraform will refuse it, as you saw in lab 103. That's why the habits upstream matter more than the rollback itself: read the plan, keep stateful resources behind versioning and backups, and let a human approve prod.

If a fix is faster than a revert, ship the fix forward. Both are just commits.

## Blue/green and canary, for this site

Both strategies exist to make a bad deploy cheap to undo or small in its blast radius. Whether they're worth building depends on how expensive undoing already is.

For this site, a rollback is a sync of the previous bundle. It takes about as long as the deploy did, and a minute of a broken homepage hurts nobody. That's cheap enough that adding machinery is hard to justify.

A blue/green version for this site would keep each release under its own prefix in the bucket (`releases/v1.1.0/`) and point the distribution's origin path at the active one. Cutover is a one-line Terraform change to the origin path, and rollback is changing it back. It costs a little storage, and one honest limit: CloudFront configuration changes take minutes to propagate, so "instant rollback" isn't instant. A CloudFront Function reading the active version from a KeyValueStore can flip faster, at the price of code you now have to own and test.

A canary version would use CloudFront's continuous deployment feature: a staging distribution receives a percentage of traffic, or only requests carrying a particular header, while everyone else gets the current release. You'd raise the percentage as the metrics hold up, and cut back if they don't. The catch is the metrics. A canary tells you nothing unless something measures error rates or latency on the canary slice and someone, or something, acts on the result. That means monitoring and alarms, which cost money and need maintenance, and traffic high enough for the numbers to mean anything. A site with a handful of visitors can't produce a signal in the canary slice.

Blue/green earns its cost when the rollback is slow or the deploy isn't atomic: an ECS service replacing running containers, a load balancer shifting target groups, a database migration alongside the code. Canary earns it when you have real traffic, a metric that detects harm automatically, and a failure that would be expensive to hit everyone with. For a static site behind a reviewer's approval, the dev-first pipeline and a fast redeploy of the last good release give you most of the protection at none of the cost. Build the heavier machinery when a real incident shows you the gap.

## Verify

```bash
gh release list --limit 5
for env in dev prod; do
  url=$(terraform -chdir=envs/$env output -raw url)
  echo "$env: $(curl -s "$url/version.json")"
done
gh api "repos/$REPO/rulesets" -q '.[].name'
```

The release list shows `v1.0.0`, `v1.1.0` and `v1.2.0`. Both environments report `v1.1.0` after the content rollback, with the same SHA. The ruleset call prints `protect-release-tags`. The root URL of both environments returns the page again, not an error.

## Cleanup

This is the end of the track, so remove everything. Order matters: environments first, because they need the state bucket and the roles to exist, then the bootstrap stack, then the bucket.

```bash
terraform -chdir=envs/prod destroy
terraform -chdir=envs/dev destroy
terraform -chdir=bootstrap destroy -var "github_repo=$REPO" -var "state_bucket=$STATE_BUCKET"
```

If anything else in the account uses the GitHub OIDC provider, remove `aws_iam_openid_connect_provider.github` from the state with `terraform state rm` before the destroy instead of deleting it.

The state bucket is versioned, so emptying it takes deleting every version and delete marker before the bucket itself:

```bash
for kind in Versions DeleteMarkers; do
  aws s3api list-object-versions --bucket "$STATE_BUCKET" \
    --query "${kind}[].[Key,VersionId]" --output text |
  while read -r key version; do
    [ "$key" = "None" ] && continue
    aws s3api delete-object --bucket "$STATE_BUCKET" --key "$key" \
      --version-id "$version" >/dev/null
  done
done
aws s3api delete-bucket --bucket "$STATE_BUCKET"
```

Last, delete the repository, which takes its environments, variables and releases with it:

```bash
gh auth refresh -s delete_repo
gh repo delete "$REPO" --yes
```

## Going further

- Add a smoke test job to `_site.yml` that fetches `version.json` after the sync and fails if the tag doesn't match.
- Generate the next version number from Conventional Commit messages instead of choosing it by hand.
- Build the origin-path blue/green variant for this site and compare its rollback time to a redeploy.
- Replace the `package` job's `gh release create` with a signed, attested bundle using `actions/attest-build-provenance`, and verify it in `_site.yml` before the sync.
