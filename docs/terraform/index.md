# Terraform

This track takes you from an empty directory to a reusable module with its state stored remotely. You write real infrastructure, apply it to your own AWS account, and tear it down again. Each lab builds on the one before it, so work through them in order.

## The labs

| Lab | What you do |
| --- | --- |
| [TF-101: First apply](./tf-101-first-apply.md) | Create one private S3 bucket. Read a plan, find the state file, destroy. |
| [TF-102: Providers and version pinning](./tf-102-providers-versions.md) | Pin Terraform and the AWS provider, commit the lock file, tag everything with `default_tags`, upgrade on purpose. |
| [TF-103: Variables, outputs and locals](./tf-103-variables-outputs.md) | Parameterize the code and build the static website: private bucket, CloudFront, Origin Access Control. |
| [TF-104: Remote state](./tf-104-remote-state.md) | Bootstrap an S3 state bucket, move your state into it, and watch locking work. |
| [TF-105: Modules](./tf-105-modules.md) | Turn the website into a module with a clear interface and call it from a root module. |

## What you need

Finish [Prerequisites](../getting-started/prerequisites.md) first: Terraform 1.10 or newer, the AWS CLI, and a role-based sign-in to an AWS account you can afford to break. Every lab says what it costs. The first three cost cents or less. The website from TF-103 onward uses CloudFront, which is free at lab traffic levels but takes several minutes to create and to delete.

## The running example

From TF-103 on, you build the same project: a static site served from a private S3 bucket through CloudFront. The code in each lab is the previous lab's code, evolved. The site content is the page in [`labs/website`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/website), copied into each lab directory so every lab stands alone.

## What comes next

The 200 level picks up where this track ends, starting with [TF-201: Environments](./tf-201-environments.md). It covers running the same code in dev and prod, testing and scanning before you apply, importing existing resources and detecting drift, and handling secrets and state safely. You'll want the module from TF-105 in hand when you get there.
