# Cloud Engineering Labs

I've had tons of help in my career: Google, teammates, leaders, and one senior Linux admin who showed me the way of the CLI. These labs are my attempt to pass that on. The goal is to get you comfortable delivering cloud solutions the way a working DevOps team does: infrastructure in Terraform, changes through pull requests, and the same code promoted from dev to prod.

## Learning path

Work through these in order. Each stage assumes the one before it.

1. **Get set up.** Install the tools and lock down your AWS account in [Prerequisites](./getting-started/prerequisites.md), then read [How labs work](./getting-started/lab-format.md).
2. **Learn the platform.** Start with [AWS](./AWS.md). The [Azure](./Azure.md) track covers the same ground with less depth.
3. **Put infrastructure in code.** Terraform lessons are being written ([#39](https://github.com/jon-the-dev/cloud-engineering-guides/issues/39), [#40](https://github.com/jon-the-dev/cloud-engineering-guides/issues/40)).
4. **Ship through a pipeline.** Read [CI/CD](./CICD.md) and try the [CI/CD labs](./devops/CICD100.md). Hands-on pipeline labs with environment promotion are tracked in [#41](https://github.com/jon-the-dev/cloud-engineering-guides/issues/41).
5. **Package and run workloads.** [Containers](./Containers.md) and [immutable images](./devops/Immutable.md).
6. **Keep it running.** The [SRE](./SRE.md) section covers SLOs, alerting, incidents and on-call.

## The running example

Most labs build on one small project: a static website served from S3 through CloudFront. It costs close to nothing to run, and it's enough to practice remote state, modules, multiple environments and a deployment pipeline. The site content lives in [`labs/website`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/website).

## Reference

- [DevOps skills and tools](./DevOps.md)
- [Databases](./Databases.md)
- [Resources](./Resources.md)
