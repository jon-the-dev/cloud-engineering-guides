# CTR-103: Run on ECS Fargate

You run the image from CTR-102 on AWS without managing a server. Fargate starts your container on capacity AWS owns, and ECS keeps the number of running copies at the number you asked for. All of it is Terraform, and you finish by rolling out a new version.

## Objectives

- Describe what a cluster, a task definition, a task and a service each are
- Deploy a container to Fargate with Terraform
- Explain the difference between the task execution role and the task role
- Read a container's output in CloudWatch Logs
- Roll out a new image tag and watch ECS replace the task

## Prerequisites

- [CTR-102](./ctr-102-scan-and-ship.md), with the ECR repository still in place and an image pushed to it
- [Prerequisites](../getting-started/prerequisites.md): AWS CLI signed in with a role, Terraform, Docker
- Code: [`labs/containers/ctr-103-ecs-fargate`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/containers/ctr-103-ecs-fargate)

The lab builds a small VPC without explaining it line by line. AWS-1xx labs cover networking.

## Cost

About $0.02 an hour while the service runs, so a few cents if you clean up the same day and roughly $13 a month if you forget. Two things bill by the hour: the Fargate task (0.25 vCPU and 0.5 GB, about $0.012 an hour in us-east-1) and its public IPv4 address ($0.005 an hour). The VPC, the cluster, the roles and a few kilobytes of logs cost nothing.

The design skips a load balancer (about $16 a month before traffic) and a NAT gateway (about $32 a month). The task sits in a public subnet with its own public IP instead. That's fine for learning how ECS works and wrong for production, and the end of this page says what production adds.

## The four nouns

A task definition is a versioned description of what to run: which image, how much CPU and memory, which ports, which roles, where logs go. Every change creates a new revision.

A task is one running copy of a task definition. On Fargate each task gets its own network interface and IP address.

A service keeps a set number of tasks running. If a task dies, the service starts another. When you point the service at a new task definition revision, it starts new tasks and stops the old ones.

A cluster is the named group that services and tasks belong to. With Fargate it holds no servers, so it's free and close to empty.

## Steps

### 1. Start the Terraform

Work in a new directory beside `infra` in your `hello-container` project:

```bash
mkdir ecs
cd ecs
```

Add `ecs` to the app's `.dockerignore` (one level up) for the same reason you added `infra`.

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
      Lab         = "ctr-103"
    }
  }
}
```

Create `variables.tf`:

```hcl
variable "region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project name, used in resource names and tags."
  type        = string
  default     = "hello-container"
}

variable "environment" {
  description = "Environment name, used in resource names and tags."
  type        = string
  default     = "dev"
}

variable "image" {
  description = "Full image URI including the tag, for example 111122223333.dkr.ecr.us-east-1.amazonaws.com/hello-container:3f2a9c1."
  type        = string
}

variable "allowed_cidr" {
  description = "CIDR allowed to reach the container port. Use your own address with /32."
  type        = string
}

variable "container_port" {
  description = "Port the container listens on."
  type        = number
  default     = 3000
}
```

`image` and `allowed_cidr` have no defaults on purpose. The image changes on every deploy, and the allowed address is yours, so neither belongs in the code.

### 2. Add the network

Create `network.tf`:

```hcl
# A small VPC with two public subnets and no NAT gateway.
# The task gets a public IP and reaches ECR and CloudWatch through the internet gateway.

data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  name = "${var.project}-${var.environment}"
}

resource "aws_vpc" "main" {
  cidr_block           = "10.20.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = {
    Name = local.name
  }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = {
    Name = local.name
  }
}

resource "aws_subnet" "public" {
  count = 2

  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(aws_vpc.main.cidr_block, 8, count.index)
  availability_zone = data.aws_availability_zones.available.names[count.index]

  tags = {
    Name = "${local.name}-public-${count.index}"
  }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = {
    Name = "${local.name}-public"
  }
}

resource "aws_route_table_association" "public" {
  count = 2

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "task" {
  name        = "${local.name}-task"
  description = "Traffic to and from the hello task"
  vpc_id      = aws_vpc.main.id

  tags = {
    Name = "${local.name}-task"
  }
}

resource "aws_vpc_security_group_ingress_rule" "app" {
  security_group_id = aws_security_group.task.id
  description       = "Container port from the allowed CIDR"
  cidr_ipv4         = var.allowed_cidr
  from_port         = var.container_port
  to_port           = var.container_port
  ip_protocol       = "tcp"
}

resource "aws_vpc_security_group_egress_rule" "https" {
  security_group_id = aws_security_group.task.id
  description       = "HTTPS out, for pulling the image and shipping logs"
  cidr_ipv4         = "0.0.0.0/0"
  from_port         = 443
  to_port           = 443
  ip_protocol       = "tcp"
}
```

The security group is the only thing between the internet and your container, so it's tight in both directions. Inbound allows port 3000 from one address, yours. Outbound allows HTTPS only, which is all the task needs to pull its image from ECR and send logs to CloudWatch.

### 3. Add the two roles

Create `iam.tf`:

```hcl
data "aws_caller_identity" "current" {}

data "aws_iam_policy_document" "ecs_tasks_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

# Execution role: used by ECS itself to pull the image and write logs.
resource "aws_iam_role" "execution" {
  name               = "${local.name}-execution"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# Task role: the identity your code runs as. This app calls no AWS APIs,
# so the role has no policies attached.
resource "aws_iam_role" "task" {
  name               = "${local.name}-task"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
}
```

People mix these two up constantly, so here's the split.

The execution role is used by ECS before and around your container: pulling the image from ECR, creating log streams, fetching secrets to inject. Your code never sees its credentials. The AWS-managed policy covers ECR pulls and log writes.

The task role is what your application code gets when it calls AWS. If the app read from an S3 bucket, the permission would go here. This app calls nothing, so the role is empty, and an empty role is the correct least-privilege answer. The mistake to avoid is giving the execution role your app's permissions, or giving the task role `AdministratorAccess` because something didn't work.

A quick way to tell which role is at fault when something breaks: if the task never starts (`CannotPullContainerError`, or a log-driver error), look at the execution role. If the task runs and your code gets `AccessDenied`, look at the task role.

### 4. Add the cluster, task definition and service

Create `main.tf`:

```hcl
resource "aws_cloudwatch_log_group" "app" {
  name              = "/ecs/${local.name}"
  retention_in_days = 7
}

resource "aws_ecs_cluster" "main" {
  name = local.name
}

resource "aws_ecs_task_definition" "app" {
  family                   = local.name
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = 256
  memory                   = 512
  execution_role_arn       = aws_iam_role.execution.arn
  task_role_arn            = aws_iam_role.task.arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([
    {
      name                   = "hello"
      image                  = var.image
      essential              = true
      readonlyRootFilesystem = true

      portMappings = [
        {
          containerPort = var.container_port
          protocol      = "tcp"
        }
      ]

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          "awslogs-group"         = aws_cloudwatch_log_group.app.name
          "awslogs-region"        = var.region
          "awslogs-stream-prefix" = "hello"
        }
      }
    }
  ])
}

resource "aws_ecs_service" "app" {
  name            = local.name
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.app.arn
  desired_count   = 1
  launch_type     = "FARGATE"

  # Makes terraform apply wait until the new task is running.
  wait_for_steady_state = true

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  network_configuration {
    subnets          = aws_subnet.public[*].id
    security_groups  = [aws_security_group.task.id]
    assign_public_ip = true
  }

  depends_on = [aws_route_table_association.public]
}
```

Things to notice:

1. Terraform creates the log group and gives it a 7-day retention. If you let ECS create it, the logs are kept forever and you pay for them forever.
2. `cpu_architecture = "X86_64"` matches the `--platform linux/amd64` you built with. A mismatch here fails at start-up with `exec format error` in the logs.
3. `readonlyRootFilesystem` stops anything in the container from writing to its own filesystem, which shuts down a whole class of attacks for an app that has no reason to write.
4. `assign_public_ip = true` is what lets the task reach ECR. Without a public IP, a NAT gateway or VPC endpoints, the image pull times out and the task never starts.
5. The circuit breaker stops a deployment whose tasks keep failing and puts the previous version back, so a bad image doesn't loop forever.
6. `wait_for_steady_state` makes `terraform apply` block until the service is healthy. Slower, and you find out about a failed deploy from the command that caused it.

Create `outputs.tf`:

```hcl
output "cluster_name" {
  description = "ECS cluster name."
  value       = aws_ecs_cluster.main.name
}

output "service_name" {
  description = "ECS service name."
  value       = aws_ecs_service.app.name
}

output "log_group" {
  description = "CloudWatch log group that holds the container's output."
  value       = aws_cloudwatch_log_group.app.name
}
```

### 5. Deploy

Tell Terraform which image to run and who may reach it. Environment variables named `TF_VAR_<name>` set Terraform variables without writing them to a file.

```bash
export AWS_REGION=us-east-1

REPO=$(terraform -chdir=../infra output -raw repository_url)
GIT_SHA=$(git rev-parse --short HEAD)

export TF_VAR_image="$REPO:$GIT_SHA"
export TF_VAR_allowed_cidr="$(curl -s https://checkip.amazonaws.com)/32"

echo "$TF_VAR_image from $TF_VAR_allowed_cidr"
```

Check the echoed image tag is one you pushed. If you've committed since the last push, `GIT_SHA` points at a commit with no image. Build and push it with the commands from CTR-102 step 7, or set `GIT_SHA` to the tag that `aws ecr describe-images --repository-name hello-container` shows.

```bash
terraform init
terraform apply
```

The plan should show 17 resources to add. The apply sits on the service for a minute or two while Fargate pulls the image and starts the task.

Add the same `.gitignore` you used in `infra`:

```text
.terraform/
*.tfstate
*.tfstate.*
```

### 6. Find the task's address

There's no load balancer, so the only address is the public IP on the task's own network interface. Getting it takes three lookups: the service's task, the task's network interface, the interface's public IP. Save them as a script, `task-ip.sh`:

```bash
#!/usr/bin/env bash
# Print the public IP of the service's running task.
set -euo pipefail

cluster=$(terraform output -raw cluster_name)
service=$(terraform output -raw service_name)

task_arn=$(aws ecs list-tasks --cluster "$cluster" --service-name "$service" \
  --desired-status RUNNING --query 'taskArns[0]' --output text)

eni_id=$(aws ecs describe-tasks --cluster "$cluster" --tasks "$task_arn" \
  --query "tasks[0].attachments[0].details[?name=='networkInterfaceId'].value" \
  --output text)

aws ec2 describe-network-interfaces --network-interface-ids "$eni_id" \
  --query 'NetworkInterfaces[0].Association.PublicIp' --output text
```

```bash
chmod +x task-ip.sh
./task-ip.sh
```

## Verify

Curl the task:

```bash
curl "http://$(./task-ip.sh):3000"
```

You should get the greeting with your commit in it, for example `Hello from a container (build 3f2a9c1)`. The build value must match `$GIT_SHA`. If the request hangs, your public IP has probably changed since you set `TF_VAR_allowed_cidr`. Set it again and re-apply.

Read the container's output:

```bash
aws logs tail "$(terraform output -raw log_group)" --since 15m
```

You should see the `listening on 0.0.0.0:3000` line the app prints at start-up.

Confirm the service has what it asked for:

```bash
aws ecs describe-services \
  --cluster "$(terraform output -raw cluster_name)" \
  --services "$(terraform output -raw service_name)" \
  --query 'services[0].{desired:desiredCount,running:runningCount,taskDefinition:taskDefinition}'
```

`desired` and `running` should both be 1.

## Deploy a new version

A deployment is a new image tag and one `terraform apply`.

1.  In `index.js` (one directory up), change the greeting to `Hello from a container on Fargate (build ${build})`. Keep the first four words so the test still passes.
2.  Commit, then build and push under the new commit's SHA:

    ```bash
    cd ..
    git add .
    git commit -m "Say where we're running"

    GIT_SHA=$(git rev-parse --short HEAD)
    docker build --platform linux/amd64 --build-arg GIT_SHA="$GIT_SHA" -t "$REPO:$GIT_SHA" .
    docker push "$REPO:$GIT_SHA"
    cd ecs
    ```

    If the push is refused, your ECR login has expired. Rerun the `docker login` command from CTR-102 step 6.

3.  Point Terraform at the new tag and apply:

    ```bash
    export TF_VAR_image="$REPO:$GIT_SHA"
    terraform apply
    ```

    The plan shows the task definition being replaced and the service updated in place. ECS starts a task from the new revision, waits for it to run, then stops the old one.

4.  Look up the address again and curl it:

    ```bash
    curl "http://$(./task-ip.sh):3000"
    ```

The response has the new wording and the new SHA, and it came from a different IP address. The old task and its address are gone. That's the practical reason services sit behind a load balancer: tasks are replaced all the time, and clients need one address that doesn't move.

To roll back, set `TF_VAR_image` to the previous tag and apply. The old image is still in ECR, unchanged, because tags are immutable.

## Cleanup

Destroy the service first, then the registry from CTR-102.

```bash
terraform destroy
cd ../infra
terraform destroy
cd ..
```

Both destroys still need the variables, so run them in the shell where you exported `TF_VAR_image` and `TF_VAR_allowed_cidr`, or export any placeholder values for them first.

Check nothing is left running:

```bash
aws ecs list-clusters --query 'clusterArns'
aws ecr describe-repositories --query 'repositories[].repositoryName'
```

Neither list should mention `hello-container`.

## What production adds

This lab's design keeps the bill near zero. A production service on ECS usually changes these things:

1. An Application Load Balancer in the public subnets gives clients one stable HTTPS address, with a certificate from ACM, and health-checks each task before sending it traffic.
2. Tasks move to private subnets with no public IPs. They reach ECR and CloudWatch through VPC endpoints or a NAT gateway, and the security group allows inbound traffic from the load balancer only.
3. At least two tasks run across two Availability Zones, with auto scaling on CPU or request count.
4. The container gets a health check, so ECS replaces a task that's running but not answering.
5. A pipeline does the build, scan, push and apply on merge, using GitHub OIDC for credentials. Nobody runs `docker push` from a laptop.
6. Secrets come from Secrets Manager or SSM Parameter Store through the task definition's `secrets` field, and the execution role gets permission to read exactly those.

## Going further

- Set `desired_count` to 2 and apply. List both tasks and note they landed in different subnets.
- Stop the running task by hand with `aws ecs stop-task` and watch the service start a replacement. Time how long the app was unreachable.
- Deploy an image tag that doesn't exist and watch the circuit breaker roll the service back. Read the service's events with `aws ecs describe-services` to see what it recorded.
- Rebuild for `linux/arm64`, change `cpu_architecture` to `ARM64`, and compare the Fargate price per hour.
- Give the task role permission to read one SSM parameter and have the app print it at start-up.
