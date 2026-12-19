# Cloud Engineering Labs

I've had tons of help in my career: Google, teammates, leaders, and one senior Linux admin who showed me the way of the CLI. These labs are my attempt to pass that on. The goal is to get you comfortable delivering cloud solutions the way a working DevOps team does: infrastructure in Terraform, changes through pull requests, and the same code promoted from dev to prod.

## Learning path

Work through these in order. Each stage assumes the one before it.

1. **Get set up.** Install the tools and lock down your AWS account in [Prerequisites](./getting-started/prerequisites.md), then read [How labs work](./getting-started/lab-format.md).
2. **Put infrastructure in code.** Work through [Terraform fundamentals](./terraform/index.md), from a first apply to remote state and modules.
3. **Learn the platform.** The [AWS](./AWS.md) labs cover accounts, IAM, networking, compute, secrets and DNS, all built with Terraform. The [Azure](./Azure.md) track is prompts only for now.
4. **Run more than one environment.** [TF-201](./terraform/tf-201-environments.md) deploys the same code to dev, test and prod. The rest of the 200 level covers tagging, testing and scanning, drift, and secrets.
5. **Ship through a pipeline.** Read [CI/CD](./CICD.md) and start the [CI/CD labs](./cicd/cicd-101-first-pipeline.md), which end with environment promotion and rollback.
6. **Package and run workloads.** [Containers](./Containers.md) and [immutable images](./devops/Immutable.md).
7. **Keep it running.** The [SRE](./SRE.md) section covers SLOs, alerting, incidents and on-call, with labs that build a dashboard, an alarm and a runbook, then break the site on purpose.

## The running example

Most labs build on one small project: a static website served from S3 through CloudFront. It costs close to nothing to run, and it's enough to practice remote state, modules, multiple environments and a deployment pipeline. The site content lives in [`labs/website`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/website).

## Reference

- [DevOps skills and tools](./DevOps.md)
- [Databases](./Databases.md)
- [Resources](./Resources.md)
