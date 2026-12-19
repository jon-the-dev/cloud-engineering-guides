# TF-204: Refactoring and drift

You'll reorganize live infrastructure without replacing any of it, adopt a resource someone created by hand, and detect when reality stops matching your code. These are the situations that separate a Terraform demo from Terraform in production: the code has to change shape while the things it manages keep running.

## Objectives

- Move resources into a module with `moved` blocks and get a plan that changes nothing
- Adopt an existing resource with an `import` block and generated configuration
- Stop managing a resource without destroying it, using a `removed` block
- Detect drift with `terraform plan -detailed-exitcode` and `-refresh-only`
- Decide what to do when someone changes a managed resource in the console

## Prerequisites

- [Prerequisites](../getting-started/prerequisites.md)
- Labs TF-101 through TF-105, and TF-201
- Code: [`labs/terraform/tf-204-refactoring-drift`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/terraform/tf-204-refactoring-drift). The root of the directory is the finished refactor. `stage-1-flat/` is the starting point, and `import.tf.example` and `removed.tf.example` hold the temporary files from steps 4 and 8.

## Cost

The same private S3 bucket and CloudFront distribution as the other labs, with no hourly charge, plus one empty scratch S3 bucket. A few cents at most if you clean up the same day.

## Steps

### 1. Start from a flat configuration

Copy the lab directory somewhere you can work, and make a working copy of the starting point next to the finished one:

```bash
cp -r /path/to/cloud-engineering-guides/labs/terraform/tf-204-refactoring-drift ~/tf-204
cd ~/tf-204
cp -r stage-1-flat work
cd work
```

Keep `work/` inside the copied directory, because its content path is `../website`. `stage-1-flat/main.tf` writes the whole site out as plain resources in one root module: the bucket, its public access block, the origin access control, the distribution, the bucket policy, and one object per file. It's the shape most Terraform has before somebody notices the same 80 lines are needed twice. Apply it. This lab uses local state to keep the focus on the refactor, and everything here works the same with the S3 backend from TF-104.

```bash
terraform init
terraform apply
```

The plan should end with `Plan: 7 to add, 0 to change, 0 to destroy.` Apply it, then take a backup of the state before you change anything:

```bash
cp terraform.tfstate ../before-refactor.tfstate
```

State files are the one thing you can't regenerate from your code. With a remote backend the equivalent is `terraform state pull > before-refactor.tfstate`. Take one before every refactor.

### 2. Move the resources into a module, the wrong way first

The goal is to replace those flat resources with a call to the module in `../modules/static-site`. The module creates the same seven resources with the same settings. From Terraform's point of view, though, `aws_s3_bucket.site` and `module.site.aws_s3_bucket.site` are different addresses, so it will read a plain move as "delete the old one, create a new one."

See it. Replace `work/main.tf` with the module call:

```hcl
# work/main.tf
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

module "site" {
  source = "./modules/static-site"

  name          = "${var.project}-${var.environment}"
  content_dir   = "${path.root}/website"
  force_destroy = true
}
```

The paths here are `./modules` and `${path.root}/website`, so the working copy needs the module and the content next to it. Copy them in, and add the files the new `main.tf` needs. The `versions.tf` is already there.

```bash
cp -r ../modules ../website .
```

```hcl
# work/variables.tf
variable "project" {
  description = "Project name, used in resource names and the Project tag."
  type        = string
  default     = "tf204"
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
```

```hcl
# work/outputs.tf
output "url" {
  description = "HTTPS address of the site."
  value       = module.site.url
}

output "bucket_name" {
  description = "Name of the private content bucket."
  value       = module.site.bucket_name
}
```

The old outputs lived in `main.tf` and went away when you replaced it. The new `main.tf` references `./modules` relative to `work/`, which is why you copied it in. Now plan:

```bash
terraform init
terraform plan
```

Read it carefully. The plan should show every flat resource being destroyed and every module resource being created, ending in `Plan: 7 to add, 0 to change, 7 to destroy.` Applying that would delete the bucket and replace the CloudFront distribution, which takes the site down and gives it a new domain name. Terraform is behaving correctly. Without more information a changed address is a different resource. A plan that destroys things you didn't mean to destroy is the thing to look for on every refactor.

### 3. Tell Terraform they moved

A `moved` block says this old address is now at that new address, so keep the real object. Create `work/moved.tf`:

```hcl
# Tells Terraform these resources were not replaced, they moved into module.site.
# Keep the blocks until every environment's state has applied them once.
moved {
  from = aws_s3_bucket.site
  to   = module.site.aws_s3_bucket.site
}

moved {
  from = aws_s3_bucket_public_access_block.site
  to   = module.site.aws_s3_bucket_public_access_block.site
}

moved {
  from = aws_cloudfront_origin_access_control.site
  to   = module.site.aws_cloudfront_origin_access_control.site
}

moved {
  from = aws_cloudfront_distribution.site
  to   = module.site.aws_cloudfront_distribution.site
}

moved {
  from = aws_s3_bucket_policy.site
  to   = module.site.aws_s3_bucket_policy.site
}

moved {
  from = aws_s3_object.site
  to   = module.site.aws_s3_object.site
}
```

`aws_s3_object.site` uses `for_each`, and moving the resource moves every instance (`"index.html"`, `"error.html"`) with it. Plan again:

```bash
terraform plan
```

Now the plan lists each resource with `has moved to`, and the summary says `Plan: 0 to add, 0 to change, 0 to destroy.` The same real bucket and distribution, under new addresses. If you see any adds or destroys, a setting in the module differs from the flat config. Fix the difference before you apply, because that difference is a real change. When the plan is clean:

```bash
terraform apply
```

Applying a pure move only rewrites the state, and no AWS API call changes anything. You can confirm the site never went down: its URL, from `terraform output url`, answers the whole time.

Keep the `moved` blocks in the code. Anyone with an older state, such as another environment you haven't applied yet, needs them. Once every state has applied the move you can delete them. A rename inside one configuration uses the same block, with both addresses at the root: `from = aws_s3_bucket.site`, `to = aws_s3_bucket.content`.

The older tool for this is `terraform state mv`. It does the same rewrite but as a command you run once on one state, with nothing in code review and nothing for other environments to replay. Prefer `moved` blocks.

### 4. Adopt something someone created by hand

A teammate created a scratch bucket in the console, and it needs to be under Terraform. Make one to stand in for it:

```bash
ACCOUNT="$(aws sts get-caller-identity --query Account --output text)"
export SCRATCH="tf204-scratch-${ACCOUNT}"
export TF_VAR_scratch_bucket_name="${SCRATCH}"
aws s3api create-bucket --bucket "${SCRATCH}"
```

If your region isn't `us-east-1`, add `--create-bucket-configuration LocationConstraint=<region>`. Now write an `import` block. It says that this address in the config should be bound to that existing real object. Create `work/import.tf`:

```hcl
variable "scratch_bucket_name" {
  description = "Name of the existing bucket to adopt."
  type        = string
}

import {
  to = aws_s3_bucket.scratch
  id = var.scratch_bucket_name
}
```

There's no `resource "aws_s3_bucket" "scratch"` yet. Terraform can write one for you from what's really there:

```bash
terraform plan -generate-config-out=generated.tf
```

Open `generated.tf`. It holds a `resource "aws_s3_bucket" "scratch"` block with every attribute Terraform read from AWS filled in, including a lot of defaults. Generated code is a first draft. Trim it to what you mean to manage and delete the rest, because every attribute you keep is something Terraform will fight to maintain. For this bucket, that's:

```hcl
resource "aws_s3_bucket" "scratch" {
  bucket = var.scratch_bucket_name
}
```

Put that in `import.tf` below the import block and delete `generated.tf`. Plan again:

```bash
terraform plan
```

It should show `1 to import` and `0 to add`. The tags the provider adds from `default_tags` may show up as a change on the bucket, and that's correct: the bucket will gain the tags every Terraform-managed resource carries. Apply:

```bash
terraform apply
```

The bucket is in state now. The import block has done its job, and you can delete it from the file, though leaving it in is harmless. Importing is the same idea as everything else in this lab: the real world and the code have to agree, and `import` makes the code catch up to the world. Before you import something in a real project, write down what else depends on it, because the first plan after an import is the first time Terraform will try to make it match your code.

### 5. Detect drift

Drift is a managed resource that changed outside Terraform. Cause some. Pretend an engineer opened the public access settings on the site bucket during an incident and forgot to close them:

```bash
BUCKET="$(terraform output -raw bucket_name)"
aws s3api put-public-access-block --bucket "${BUCKET}" \
    --public-access-block-configuration \
    BlockPublicAcls=false,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
```

Terraform doesn't notice by itself. It notices when it plans, because every plan refreshes first, reading the real settings of every managed resource. The command to use in automation is:

```bash
terraform plan -detailed-exitcode
echo $?
```

The exit code is the signal. `0` means the plan is empty, `1` means the plan failed, and `2` means there's a diff. You should get `2`, and the plan should show `module.site.aws_s3_bucket_public_access_block.site` will be updated in place, with `block_public_acls` going from `false` to `true`. Terraform's plan says what it would do to fix it.

If you only want to see what changed outside Terraform, without proposing fixes, use a refresh-only plan:

```bash
terraform plan -refresh-only
```

It should report `Objects have changed outside of Terraform` and list the one difference. It's the right tool when you want to understand drift before deciding anything.

### 6. Decide what to do about drift

There are three answers, and which is right depends on the change.

Revert it. Apply, and Terraform puts the setting back. This is the answer for anything that weakens security or that nobody can justify, and this change qualifies.

```bash
terraform apply
```

Accept it. If the console change was right, such as a tag someone added or a timeout that was tuned during an outage, update the code to match, then record the new reality in state with a refresh-only apply. You can run `terraform apply -refresh-only` to write what's really there into state without changing anything in AWS. Then edit the config until `plan` is empty.

Ignore it. Some attributes are legitimately managed elsewhere, such as a tag a cost tool writes or a desired count an autoscaler changes. Tell Terraform to stop caring about that one attribute:

```hcl
resource "aws_s3_bucket" "scratch" {
  bucket = var.scratch_bucket_name

  lifecycle {
    ignore_changes = [tags["LastScannedBy"]]
  }
}
```

Use `ignore_changes` sparingly and name the exact attribute. Ignoring a whole resource hides every future drift on it.

Whichever you choose, don't leave it undecided. A plan that always shows a few known differences trains everyone to stop reading plans.

### 7. Check for drift on a schedule

Drift only matters if someone finds out. Create `scripts/drift-check.sh`, which turns the exit code into one line a scheduler can report:

```bash
#!/usr/bin/env bash
# Report whether a Terraform directory matches reality.
# Exit codes: 0 no drift, 2 drift or pending changes, 1 the plan failed.
set -uo pipefail

dir="${1:?usage: drift-check.sh <terraform directory>}"

terraform -chdir="${dir}" plan -detailed-exitcode -input=false -lock=false -no-color >/dev/null
status=$?

case "${status}" in
  0) echo "OK     ${dir}: no changes" ;;
  2) echo "DRIFT  ${dir}: plan is not empty, run terraform plan there to see why" ;;
  *) echo "ERROR  ${dir}: terraform plan failed" ;;
esac

exit "${status}"
```

```bash
chmod +x scripts/drift-check.sh
./scripts/drift-check.sh work
```

It uses `-lock=false` because a read-only check shouldn't block, or be blocked by, a real apply. In the CI/CD track you'll run it on a schedule for each environment from TF-201 and open an issue when it exits `2`. For now, run it by hand against `work`. It should print `OK` after you reverted the change, and `DRIFT` if you run it again after repeating the `put-public-access-block` command.

### 8. Stop managing a resource without destroying it

The scratch bucket belongs to another team after all. Remove it from your state and leave the bucket alone. If you only delete the resource block, the next plan would destroy the real bucket. A `removed` block says forget it instead. Delete `work/import.tf` entirely, which removes the resource block, the import block and the variable, and create `work/removed.tf`:

```hcl
removed {
  from = aws_s3_bucket.scratch

  lifecycle {
    destroy = false
  }
}
```

```bash
unset TF_VAR_scratch_bucket_name
terraform plan
```

The plan should say the bucket will no longer be managed by Terraform, but will not be destroyed. Apply, and confirm it still exists:

```bash
terraform apply
aws s3api head-bucket --bucket "${SCRATCH}"
```

`head-bucket` prints nothing and exits `0` if the bucket exists. Like `moved` blocks, `removed` blocks stay until every state has applied them.

## Verify

The refactored working copy should now be at rest:

```bash
terraform plan -detailed-exitcode
echo $?
```

You should get `0` and `No changes. Your infrastructure matches the configuration.` Compare your `work/` files with the finished lab: `moved.tf`, `main.tf`, `variables.tf` and `outputs.tf` at the root of `~/tf-204` should match yours.

## Cleanup

Destroy the site. The scratch bucket is no longer in state, so delete it yourself:

```bash
terraform destroy
aws s3api delete-bucket --bucket "${SCRATCH}"
```

Then remove the working directory:

```bash
cd ~ && rm -rf ~/tf-204
```

## Going further

- Move the module call one level deeper, into a wrapper module, and write the `moved` blocks that keep the plan empty.
- Rename `module.site` to `module.website` and use a single `moved` block for the whole module.
- Use `terraform apply -refresh-only` to accept a harmless drift, such as an extra tag, and then update the code until `plan` is empty.
- Import a CloudFront distribution you created in the console, and see how much of the generated configuration you can delete.
