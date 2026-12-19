# Containers

A container image packages an application with everything it needs to run, so the thing you tested is the thing you deploy. This track takes one small web server from a Dockerfile on your laptop to a running service on AWS.

## Labs

Do them in order. Each one uses what the last one built.

| Lab | What you do | Cost |
| --- | --- | --- |
| [CTR-101: Build and run an image](./containers/ctr-101-build-and-run.md) | Write a Dockerfile with a pinned base, a multi-stage build and a non-root user, then run it locally | $0 |
| [CTR-102: Scan and ship](./containers/ctr-102-scan-and-ship.md) | Scan the image with trivy, fix a finding, create an ECR repository with Terraform, push an image tagged by git SHA | Under $0.01 |
| [CTR-103: Run on ECS Fargate](./containers/ctr-103-ecs-fargate.md) | Deploy the image as an ECS service with Terraform, read its logs, roll out a new version | About $0.02 an hour |

You need Docker for all three, and an AWS account, the AWS CLI and Terraform from CTR-102 on. The [prerequisites](./getting-started/prerequisites.md) page covers the setup.

## After the labs

[Kubernetes: where to go next](./containers/kube-labs.md) explains what ECS doesn't teach you and a sensible order to learn Kubernetes in.

Containers aren't the only way to ship an unchanging artifact. The [Packer lab](./devops/Packer.md) bakes a machine image for EC2 using the same idea, and [Immutable infrastructure](./devops/Immutable.md) explains why both work the way they do.
