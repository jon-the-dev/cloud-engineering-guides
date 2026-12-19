# CTR-102: Scan and ship

An image is mostly other people's code: a Linux distribution, a language runtime, and whatever those pulled in. In this lab you scan the image from CTR-101 for known vulnerabilities, fix what the scan finds, then push the image to a private registry (Amazon ECR) that you create with Terraform.

## Objectives

- Scan an image with trivy and read a finding
- Fix base-image findings by moving to a newer base
- Create an ECR repository in Terraform with scan-on-push, immutable tags and a lifecycle policy
- Authenticate Docker to ECR without storing a password
- Tag images by git commit and explain why `latest` is a bad deployment tag

## Prerequisites

- [CTR-101](./ctr-101-build-and-run.md), with the `hello-container` directory and its git history still on your machine
- [Prerequisites](../getting-started/prerequisites.md): AWS CLI signed in with a role, Terraform, Docker
- [trivy](https://trivy.dev/latest/getting-started/installation/) installed (`brew install trivy` on macOS). `trivy --version` should print a version.
- Code: [`labs/containers/ctr-102-scan-and-ship`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/containers/ctr-102-scan-and-ship)

This lab writes a few Terraform files and runs `init`, `apply` and `destroy`. If you've never done that, do TF-101 first.

## Cost

Under $0.01. ECR charges $0.10 per GB-month for storage and the image is around 60 MB. Basic scanning on push is free. Nothing here bills by the hour.

## Steps

### 1. Scan the image you built

From the `hello-container` directory:

```bash
trivy image --severity HIGH,CRITICAL hello:dev
```

If `hello:dev` is gone, rebuild it with `docker build -t hello:dev .` first.

The first run downloads a vulnerability database, then prints one table per thing it scanned. For this image that's usually two: the Alpine OS packages, and the Node.js packages that ship inside the base image as part of `npm`.

What you see depends on the day you run it. The base image in CTR-101 was current when the lab was written, and new vulnerabilities are published against old software every day. Zero findings today doesn't mean zero next month, which is why scanning belongs in a pipeline and in the registry, and isn't something you do once.

### 2. Scan an old base so you have something to read

To guarantee findings, build the same app on a base image from November 2024. This is why the tag is a build argument.

```bash
docker build --build-arg NODE_TAG=22.11.0-alpine3.20 -t hello:old .
trivy image --severity HIGH,CRITICAL hello:old
```

Each row is one finding. The columns to read, in order:

| Column | What it tells you |
| --- | --- |
| Library | The package that has the flaw, for example `libcrypto3` or `cross-spawn` |
| Vulnerability | The CVE identifier. Search for it to read the details. |
| Severity | How bad it is in general, which may not be how bad it is for you |
| Status | `fixed` means a patched version exists. `affected` means there's no fix yet. |
| Installed Version | What's in your image |
| Fixed Version | The version you need to reach |

Pick one row with status `fixed` and answer two questions. Where did this package come from? (The table heading says whether it's an OS package or a Node package, and you didn't add either, so it came from the base image.) What's the smallest change that gets you to the fixed version?

### 3. Fix it by moving the base

For findings that come from the base image, the fix is nearly always a newer base. Don't patch packages by hand with `apk upgrade` in your Dockerfile. That works today and leaves you with an image nobody can reproduce.

You already have the fix, because `hello:dev` is the same app on a newer base. Compare the two totals:

```bash
trivy image --severity HIGH,CRITICAL --quiet hello:old | grep Total
trivy image --severity HIGH,CRITICAL --quiet hello:dev | grep Total
```

When `hello:dev` itself has findings (it will, eventually), do the same thing for real:

1. Look up the newest LTS tag on the [official Node image page](https://hub.docker.com/_/node). Take the full version with the Alpine release, like `26.15.1-alpine3.24`, not a floating tag like `lts-alpine`.
2. Change the `ARG NODE_TAG=` line at the top of the Dockerfile.
3. Rebuild, which reruns your test against the new runtime, and scan again.
4. Commit the one-line change.

Some findings will have no fixed version yet. You can't fix those by upgrading, so hide them from the gate and review them separately:

```bash
trivy image --severity HIGH,CRITICAL --ignore-unfixed hello:dev
```

### 4. Turn the scan into a gate

A scan that only prints a table is easy to ignore. `--exit-code 1` makes trivy fail when it finds something, which is what stops a pipeline.

```bash
trivy image --exit-code 1 --severity CRITICAL --ignore-unfixed hello:old
echo "exit code: $?"
```

A non-zero exit code means the gate would block this image. Run the same command against `hello:dev` and compare. CICD-1xx labs show where a step like this goes in a pipeline.

`docker scout cves hello:dev` does a similar job if you're signed in to Docker Hub, and `docker scout recommendations hello:dev` suggests a newer base tag. The older `docker scan` command has been removed from Docker, so ignore tutorials that use it.

### 5. Create the registry

Make a directory for the Terraform next to your app code:

```bash
mkdir infra
cd infra
```

That puts Terraform's working files, including a provider binary of several hundred megabytes, inside the directory Docker uses as its build context. Add a line to the app's `.dockerignore` (one level up) so they aren't uploaded to the builder on every build:

```text
infra
```

The lab directory in the repo holds the four Terraform files that follow.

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
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "ctr-102"
    }
  }
}
```

Create `variables.tf`:

```hcl
variable "region" {
  description = "AWS region for the repository."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project name, used in the repository name and tags."
  type        = string
  default     = "hello-container"
}

variable "environment" {
  description = "Environment name, used in tags."
  type        = string
  default     = "dev"
}
```

Create `main.tf`:

```hcl
resource "aws_ecr_repository" "app" {
  name                 = var.project
  image_tag_mutability = "IMMUTABLE"

  # Lets terraform destroy remove the repository while it still holds images.
  # Fine for a lab. Leave it off for a repository you care about.
  force_delete = true

  image_scanning_configuration {
    scan_on_push = true
  }
}

resource "aws_ecr_lifecycle_policy" "app" {
  repository = aws_ecr_repository.app.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Keep the newest 10 images"
        selection = {
          tagStatus   = "any"
          countType   = "imageCountMoreThan"
          countNumber = 10
        }
        action = {
          type = "expire"
        }
      }
    ]
  })
}
```

Three settings do the work here.

`image_tag_mutability = "IMMUTABLE"` means a tag can be pushed once. Nobody can push different contents under a tag that's already deployed, by accident or on purpose.

`scan_on_push = true` has ECR scan every image as it arrives, so you get a second opinion that doesn't depend on anyone remembering to run trivy.

The lifecycle policy deletes all but the newest ten images. Without one, a repository that gets a push on every commit grows until someone notices the bill.

Create `outputs.tf`:

```hcl
output "repository_url" {
  description = "Push and pull images at this address."
  value       = aws_ecr_repository.app.repository_url
}

output "registry" {
  description = "Registry hostname to pass to docker login."
  value       = split("/", aws_ecr_repository.app.repository_url)[0]
}
```

Apply it:

```bash
terraform init
terraform apply
```

The plan should show two resources to add. This lab keeps Terraform state in a local file to stay short. TF-1xx labs cover remote state in S3, which is what you'd use for anything shared.

Add a `.gitignore` in `infra` so state never gets committed:

```text
.terraform/
*.tfstate
*.tfstate.*
```

### 6. Sign Docker in to ECR

ECR doesn't have passwords. You trade your AWS role session for a token that's good for 12 hours and pipe it straight into `docker login`, so it never lands in your shell history or a file you might commit.

```bash
export AWS_REGION=us-east-1

REGISTRY=$(terraform output -raw registry)
REPO=$(terraform output -raw repository_url)

aws ecr get-login-password \
  | docker login --username AWS --password-stdin "$REGISTRY"
```

You should see `Login Succeeded`. In a pipeline the same command runs after the job gets AWS credentials through GitHub OIDC, with no stored keys.

### 7. Tag by commit and push

Go back to the app directory and commit what you have, including the Terraform:

```bash
cd ..
git add .
git commit -m "Add ECR repository"
```

Build with the commit's short SHA as the tag, and pass the same value into the image:

```bash
GIT_SHA=$(git rev-parse --short HEAD)

docker build \
  --platform linux/amd64 \
  --build-arg GIT_SHA="$GIT_SHA" \
  -t "$REPO:$GIT_SHA" .

docker push "$REPO:$GIT_SHA"
```

The tag is the commit, not `latest`, for three reasons. `latest` tells you nothing about what's running, where a SHA takes you to the exact source with `git show`. Rolling back to `latest` is meaningless, where rolling back to the previous SHA is one variable change. And with immutable tags the second push of `latest` would be rejected anyway.

`--platform linux/amd64` builds for the x86 machines CTR-103 runs the image on. If your laptop has an ARM processor, Docker emulates x86 for the build, which is slower and fine for an image this small.

!!! warning "Commit before you build"
    The tag claims the image was built from that commit. If you have uncommitted changes, the claim is false. `git status --short` should print nothing before you run `docker build`.

## Verify

List what's in the repository:

```bash
aws ecr describe-images \
  --repository-name hello-container \
  --query 'imageDetails[].{tags:imageTags,pushed:imagePushedAt,scan:imageScanStatus.status}'
```

You should see one image whose tag is your short SHA. The scan status moves from `IN_PROGRESS` to `COMPLETE` within a minute or so.

Read ECR's own scan result:

```bash
aws ecr describe-image-scan-findings \
  --repository-name hello-container \
  --image-id imageTag="$GIT_SHA" \
  --query 'imageScanFindings.findingSeverityCounts'
```

The output is a count per severity, or `null` or an empty object when ECR found nothing. ECR's basic scan covers OS packages only, so it can report fewer findings than trivy did.

Prove tags are immutable by pushing a different image under the same tag:

```bash
docker tag hello:old "$REPO:$GIT_SHA"
docker push "$REPO:$GIT_SHA"
```

The push should fail with an error that says the tag already exists and can't be overwritten because the repository is immutable. Put the tag back where it belongs afterwards by rerunning the `docker build` command from step 7. It finishes in seconds from cache.

## Cleanup

If you're going straight on to CTR-103, keep the repository and come back to this section when you finish that lab.

```bash
cd infra
terraform destroy
cd ..
```

`force_delete` lets the destroy remove the repository and the images in it. Then remove the local images:

```bash
docker image rm hello:old "$REPO:$GIT_SHA"
```

## Going further

- Run `trivy config infra` to scan the Terraform itself for misconfigurations, and read what it says about the repository.
- Generate a software bill of materials with `trivy image --format cyclonedx --output sbom.json hello:dev` and look at how many components a "hello world" image contains.
- Create a `.trivyignore` file that accepts one specific CVE, with a comment saying why and when to revisit it. That's how a team records a risk decision without turning the gate off.
- Add a second lifecycle rule that expires untagged images after a day, with a lower `rulePriority` number so it runs first.
- Sign the image with [cosign](https://docs.sigstore.dev/cosign/signing/signing_with_containers/) and verify the signature before pulling.
