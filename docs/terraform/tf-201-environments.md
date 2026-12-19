# TF-201: Environments

You'll deploy one module to three environments (dev, test and prod) from three directories, each with its own state file, and promote a change through them by hand. Getting this layout right matters more than any other Terraform habit, because every mistake that reaches production does so through the way environments are separated.

## Objectives

- Lay out a repo with one root module per environment and a shared module underneath
- Give each environment its own state, so a bad apply in dev can't touch prod
- Decide what belongs in per-environment configuration and what must stay identical
- Promote a change dev, then test, then prod, reading the plan at each step
- Choose between directories, workspaces and a single root with per-environment files
- Extend the layout to one AWS account per environment

## Prerequisites

- [Prerequisites](../getting-started/prerequisites.md)
- Labs TF-101 through TF-105. This lab uses the S3 state bucket from TF-104 and a static-site module like the one TF-105 teaches you to write.
- Code: [`labs/terraform/tf-201-environments`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/terraform/tf-201-environments). The directory holds the finished state, so `security_headers_enabled` is already `true` in all three environments. Start with `false` and flip it in step 7.

## Cost

CloudFront and S3 have no hourly charge. Three small sites with no traffic cost a few cents per month, and next to nothing if you clean up the same day. The state bucket from TF-104 is already paid for.

## How the layout works

Here's the finished tree. Everything under `modules/` and `website/` is shared. Everything under `envs/` is one deployable unit.

```text
tf-201-environments/
├── modules/
│   └── static-site/          # private S3 bucket + CloudFront with OAC
├── website/                  # the files the site serves
└── envs/
    ├── dev/
    │   ├── backend.tf        # state key: tf-201/dev/terraform.tfstate
    │   ├── main.tf           # provider, default_tags, one module call
    │   ├── outputs.tf
    │   ├── terraform.tfvars  # dev's sizes and switches
    │   ├── variables.tf
    │   └── versions.tf
    ├── test/                 # same files, different values
    └── prod/                 # same files, different values
```

You run Terraform from inside `envs/dev`, `envs/test` or `envs/prod`. Each is a complete root module with its own backend, so `terraform plan` in `envs/prod` can only ever read and write prod's state. The code that builds the infrastructure lives once, in the module.

The module is the same private S3 bucket behind CloudFront with Origin Access Control that you built in TF-103, wrapped as a module in TF-105. This lab doesn't re-teach it. You'll copy a finished version and spend your time on how it's deployed.

## Steps

### 1. Set up the directory and copy the shared code

Work in a fresh directory outside the repo so you can commit it to your own repository later. Set the state bucket from TF-104 as a shell variable, because nothing in the code should hard-code it.

```bash
export STATE_BUCKET="<your state bucket name>"
mkdir -p ~/tf-201/envs && cd ~/tf-201
cp -r /path/to/cloud-engineering-guides/labs/terraform/tf-201-environments/modules .
cp -r /path/to/cloud-engineering-guides/labs/terraform/tf-201-environments/website .
```

Replace `/path/to/cloud-engineering-guides` with where you cloned the repo. The module's interface is what the environments talk to, so read its `variables.tf`. This is trimmed to the names and types (the real file also has descriptions and validates `price_class`):

```hcl
variable "name" { type = string }                              # prefix for resource names
variable "content_dir" { type = string }                       # files to upload
variable "price_class" { default = "PriceClass_100" }          # CloudFront edge coverage
variable "force_destroy" { default = false }                   # allow deleting a non-empty bucket
variable "versioning_enabled" { default = false }              # keep old object versions
variable "security_headers_enabled" { default = false }        # managed security headers policy
```

The last four are the knobs an environment is allowed to turn. `name` and `content_dir` are wiring.

### 2. Write the dev environment

Create `envs/dev` and put six files in it. Start with the versions, which are identical in every environment:

```hcl
# envs/dev/versions.tf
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

The backend block is where environments are separated. The key is written into the file, so this directory can't accidentally use another environment's state. The bucket and region can't hold variables (backend blocks are read before variables exist), so you pass them at `init` time.

```hcl
# envs/dev/backend.tf
terraform {
  backend "s3" {
    key          = "tf-201/dev/terraform.tfstate"
    use_lockfile = true
    encrypt      = true
  }
}
```

The variables file declares what an environment can set. Values come from `terraform.tfvars` in the same directory, which Terraform loads automatically. That means there's no `-var-file` flag to forget or get wrong.

```hcl
# envs/dev/variables.tf
variable "project" {
  description = "Project name, used in resource names and the Project tag."
  type        = string
  default     = "tf201"
}

variable "region" {
  description = "AWS region for the environment."
  type        = string
  default     = "us-east-1"
}

variable "allowed_account_ids" {
  description = "Account IDs this environment may run against. Null disables the check."
  type        = list(string)
  default     = null
}

variable "deploy_role_arn" {
  description = "Role to assume in the target account. Null uses the credentials as they are."
  type        = string
  default     = null
}

variable "price_class" {
  description = "CloudFront price class."
  type        = string
}

variable "force_destroy" {
  description = "Allow destroying the bucket while it still holds objects."
  type        = bool
}

variable "versioning_enabled" {
  description = "Keep old versions of every object."
  type        = bool
}

variable "security_headers_enabled" {
  description = "Attach the managed security headers policy."
  type        = bool
}
```

The last four have no default on purpose. An environment must state them, so nobody inherits a setting by accident.

`main.tf` is short. The environment's name is a local, written in the file, not a variable. A variable could be overridden with `-var environment=prod` while you're sitting in the dev directory. A local can't.

```hcl
# envs/dev/main.tf
locals {
  environment = "dev"
}

provider "aws" {
  region              = var.region
  allowed_account_ids = var.allowed_account_ids

  dynamic "assume_role" {
    for_each = var.deploy_role_arn == null ? [] : [var.deploy_role_arn]

    content {
      role_arn = assume_role.value
    }
  }

  default_tags {
    tags = {
      Project     = var.project
      Environment = local.environment
      ManagedBy   = "terraform"
    }
  }
}

module "site" {
  source = "../../modules/static-site"

  name                     = "${var.project}-${local.environment}"
  content_dir              = "${path.root}/../../website"
  price_class              = var.price_class
  force_destroy            = var.force_destroy
  versioning_enabled       = var.versioning_enabled
  security_headers_enabled = var.security_headers_enabled
}
```

The `assume_role` and `allowed_account_ids` lines do nothing yet, because their variables default to null. You'll use them in step 9.

```hcl
# envs/dev/outputs.tf
output "environment" {
  description = "Which environment this directory deploys."
  value       = local.environment
}

output "url" {
  description = "HTTPS address of the site."
  value       = module.site.url
}

output "bucket_name" {
  description = "Name of the private content bucket."
  value       = module.site.bucket_name
}
```

And the values. Dev is the cheap, disposable one:

```hcl
# envs/dev/terraform.tfvars
price_class              = "PriceClass_100"
force_destroy            = true
versioning_enabled       = false
security_headers_enabled = false
```

### 3. Initialize and apply dev

```bash
cd envs/dev
terraform init \
  -backend-config="bucket=${STATE_BUCKET}" \
  -backend-config="region=us-east-1"
terraform plan
```

Read the plan before you apply. It should list seven resources to add: the bucket, its public access block, the origin access control, the distribution, the bucket policy, and two objects (`index.html` and `error.html`). The summary line reads `Plan: 7 to add, 0 to change, 0 to destroy.`

```bash
terraform apply
```

Type `yes` when prompted. CloudFront takes a few minutes to deploy, and `apply` waits for it.

### 4. Create test and prod

Copying the directory is the whole technique. The three environments are supposed to look alike, and the differences are supposed to be easy to spot.

```bash
cd ..
cp -r dev test
cp -r dev prod
rm -rf test/.terraform prod/.terraform
```

In each new directory change exactly three things. In `test`:

1. `main.tf`: set `environment = "test"` in the `locals` block.
2. `backend.tf`: set `key = "tf-201/test/terraform.tfstate"`.
3. `terraform.tfvars`: use the test values below.

Do the same in `prod` with `"prod"`, `tf-201/prod/terraform.tfstate` and the prod values. The values differ like this:

```hcl
# envs/test/terraform.tfvars
price_class              = "PriceClass_100"
force_destroy            = true
versioning_enabled       = true
security_headers_enabled = false
```

```hcl
# envs/prod/terraform.tfvars
price_class              = "PriceClass_200"
force_destroy            = false
versioning_enabled       = true
security_headers_enabled = false
```

Check that you changed only those things:

```bash
diff -r -x .terraform -x .terraform.lock.hcl dev test
diff -r -x .terraform -x .terraform.lock.hcl dev prod
```

The output should show `main.tf`, `backend.tf` and `terraform.tfvars` and nothing else. A fourth file in that diff means someone let the environments drift apart in code, which is the thing this layout exists to prevent.

Apply both:

```bash
cd test
terraform init -backend-config="bucket=${STATE_BUCKET}" -backend-config="region=us-east-1"
terraform apply
cd ../prod
terraform init -backend-config="bucket=${STATE_BUCKET}" -backend-config="region=us-east-1"
terraform apply
```

Each plan should say `Plan: 8 to add`, one more than dev because versioning is on.

### 5. Confirm the state is separate

```bash
aws s3 ls "s3://${STATE_BUCKET}/tf-201/" --recursive
```

You should see three objects, one under each of `tf-201/dev/`, `tf-201/test/` and `tf-201/prod/`. That separation is the blast radius control. A `terraform destroy`, a corrupted state file, or a lock left behind by a crashed run affects one environment. Try it: run `terraform plan` in `prod` after changing something in `dev`. Prod reports `No changes` because it has never heard of dev's state.

### 6. Know what may differ and what mustn't

Look at the three `terraform.tfvars` files. Everything in them is a value that sensibly differs between environments.

Size and cost settings, such as `price_class`, differ because prod serves more traffic from more locations. Safety switches, such as `force_destroy` and `versioning_enabled`, differ because prod keeps history and refuses to delete a bucket that holds data. Names and addresses differ too: the resource name prefix and, in a real deployment, the domain (`dev.example.com`, `test.example.com`, `example.com`). So does where it runs, meaning region and account.

What must not differ is the shape of the infrastructure. The same module, the same resources, the same security settings (private bucket, HTTPS only, origin access control). If prod has a resource that dev doesn't, then dev can't tell you whether a change to it is safe. When you catch yourself adding `count = var.environment == "prod" ? 1 : 0` inside a module, ask whether dev should have that resource too, even at a smaller size. Usually it should.

The rule of thumb: a variable can change how big or how protected something is, not whether the thing exists. The `security_headers_enabled` flag in this lab is the exception, and it's temporary. It's a rollout switch you'll use in the next step. Once all three environments have it on, delete the flag and make it the default.

### 7. Promote a change by hand

Turning on the security headers policy is a real change to a live distribution. Promote it through the environments in order, and stop if anything looks wrong.

Start in dev. Edit `envs/dev/terraform.tfvars` so the last line reads:

```hcl
security_headers_enabled = true
```

```bash
cd ~/tf-201/envs/dev
terraform plan
```

The plan should show one in-place change to the distribution (`response_headers_policy_id`) and nothing else: `Plan: 0 to add, 1 to change, 0 to destroy.` If it shows anything being replaced or destroyed, stop and find out why before you apply.

```bash
terraform apply
curl -sI "$(terraform output -raw url)" | grep -iE 'strict-transport-security|x-content-type-options|x-frame-options'
```

You should now see the security headers in the response. Before the change, those lines were missing. Now repeat for test, then prod. Edit that environment's `terraform.tfvars`, run `plan`, read it, run `apply`, run the `curl`.

Doing this by hand makes three things visible that a pipeline would otherwise hide. Each environment's plan is a separate decision. The same code produced a different plan in each place because each had different state. And the order is a rule you follow, because nothing enforces it. In the CI/CD track you'll make a pipeline apply dev on merge and hold prod behind an approval, so the order stops depending on memory.

Here the promoted change was a flag in a tfvars file. The other common case is a change to the module itself. When the module lives in the same repo, as it does here, editing it changes all three environments' plans at once, but nothing is applied until you apply each one. When the module is versioned in its own repo or registry, you promote by bumping the version in `envs/dev/main.tf`, then test, then prod. TF-105 covers module sources.

### 8. Compare the other ways to separate environments

Directories aren't the only way. Here are the other two, and when each is the better choice.

Workspaces keep one directory and one set of files, and select a state with `terraform workspace select`. The S3 backend stores each workspace's state under a different key. The code is the same for every environment, the values come from a map keyed by `terraform.workspace`, and there's one thing to maintain.

```hcl
locals {
  environment = terraform.workspace
  price_class = { dev = "PriceClass_100", test = "PriceClass_100", prod = "PriceClass_200" }[terraform.workspace]
}
```

The weakness is that the current workspace is invisible state held in a file on your machine (`.terraform/environment`). Running `terraform apply` while the wrong workspace is selected is easy, and the command line looks the same either way. Workspaces also share one backend configuration, one provider configuration and one set of credentials, so they can't put environments in different accounts. They fit best for many identical, short-lived copies of one thing, such as a branch preview environment for each pull request.

A single root with per-environment files keeps one directory but passes the environment in from outside:

```bash
terraform init -reconfigure -backend-config=dev.s3.tfbackend
terraform apply -var-file=dev.tfvars
```

It has the least duplication and you can read the whole stack in one place. The risk is the same as workspaces: the environment is a pair of flags, and `-backend-config=dev.s3.tfbackend` with `-var-file=prod.tfvars` is a valid command that applies prod's settings to dev's state. You have to run `-reconfigure` every time you switch, and forgetting it points Terraform at the previous environment's state. Wrap it in a Makefile or a pipeline so the two flags can't be mismatched. It fits when environments are genuinely identical except for values, and a script or pipeline owns the commands.

Directories cost you some copied boilerplate, about 30 lines per environment. In return, the environment is chosen by where you are, which you can see in your shell prompt, and each one can differ in backend, provider and credentials. That's why they're the default for anything that has a prod. You can also grant a pipeline access to `envs/dev` and not `envs/prod`, and a code review shows a change to one environment as a change to one directory.

### 9. Give each environment its own AWS account

Separate state protects against Terraform mistakes. It doesn't protect against a leaked credential, an over-broad IAM policy, or a service quota exhausted by a load test in dev. Separate AWS accounts do. Most organizations that run production workloads put prod in its own account for that reason, and test and dev in theirs.

The layout you built already supports this. Two variables are waiting in each environment. Say prod moves to account `333333333333`, and that account has a role named `terraform-deploy` that your pipeline's identity is allowed to assume. In `envs/prod/terraform.tfvars`:

```hcl
allowed_account_ids = ["333333333333"]
deploy_role_arn     = "arn:aws:iam::333333333333:role/terraform-deploy"
```

The provider block you wrote in step 2 now assumes that role for every AWS call, and `allowed_account_ids` makes Terraform refuse to run if the credentials land in any other account. That second setting is a cheap guard. It turns "I applied dev's config to prod" from an incident into an error message.

The backend doesn't need to move. Keep every environment's state in one bucket in a tooling account. The backend authenticates with your original credentials, and only the provider assumes the target role. One consequence: that state bucket can reveal the shape of all three accounts, so tighten who can read it. TF-205 shows how.

Creating the accounts and the deploy roles is a separate job, covered by the AWS track. Nothing in the module or the directory layout changes.

## Verify

Each environment reports itself and has a live URL:

```bash
cd ~/tf-201/envs/prod
terraform output
```

You should see `environment = "prod"`, a `bucket_name` containing `tf201-prod`, and a `url` ending in `.cloudfront.net`. Open the URL, or:

```bash
curl -sI "$(terraform output -raw url)" | head -n 1
```

The first line should be `HTTP/2 200`. Repeat for dev and test, and check that each one reports its own name.

## Cleanup

Destroy in the reverse of the order you promoted in. Prod is set to refuse deleting a bucket that holds objects, so that's the one that needs help. In `envs/prod/terraform.tfvars` set `force_destroy = true`, then:

```bash
cd ~/tf-201/envs/prod
terraform apply
terraform destroy
cd ../test
terraform destroy
cd ../dev
terraform destroy
```

The `apply` only changes the bucket's `force_destroy` flag, which has to be saved in state before a destroy can honour it. Leave the state bucket alone if you're continuing with other labs. Otherwise remove the three state objects:

```bash
aws s3 rm "s3://${STATE_BUCKET}/tf-201/" --recursive
```

If the state bucket has versioning on, this leaves delete markers and old versions behind. They cost almost nothing.

## Going further

- Add a fourth environment, `staging`, and notice how few lines it takes. Then notice how many places mention the list of environments, and decide whether that's a problem.
- Replace the relative `source = "../../modules/static-site"` with a git tag reference and promote a module change by bumping the tag in each environment in turn.
- Add `allowed_account_ids` to all three tfvars files with your own account ID and confirm that pointing a directory at credentials for a different account fails.
- Write a short Makefile with `plan-dev`, `plan-test` and `plan-prod` targets that run `terraform -chdir=envs/<env> plan`.
