# Prerequisites

Do this once before your first lab.

## Tools

Install these and confirm each one runs.

| Tool | Used for | Check |
| --- | --- | --- |
| [Git](https://git-scm.com/downloads) | Everything | `git --version` |
| [Terraform](https://developer.hashicorp.com/terraform/install) 1.10 or newer | All infrastructure labs | `terraform version` |
| [AWS CLI v2](https://docs.aws.amazon.com/cli/latest/userguide/getting-started-install.html) | Verifying what you built | `aws --version` |
| [GitHub CLI](https://cli.github.com/) | Pipeline labs | `gh --version` |
| [Docker](https://docs.docker.com/get-started/get-docker/) | Container labs | `docker version` |

Terraform 1.10 is the floor because the labs lock remote state with an S3 lockfile, which older versions don't support.

## A GitHub account

The pipeline labs run on GitHub Actions. A free account is enough. Fork or clone this repo so you have the lab code locally:

```bash
git clone https://github.com/jon-the-dev/cloud-engineering-guides.git
cd cloud-engineering-guides/labs
```

## An AWS account you can afford to break

Use a personal or sandbox account. Don't run labs in an account that hosts anything you care about.

Before you create a single resource:

1. Turn on MFA for the root user, then stop using root.
2. Sign in with a role, either through IAM Identity Center or an IAM role you assume. Don't create an IAM user with long-lived access keys.
3. Create a monthly budget with an email alert so a forgotten resource can't surprise you.

```bash
aws budgets create-budget \
  --account-id "$(aws sts get-caller-identity --query Account --output text)" \
  --budget '{"BudgetName":"labs","BudgetLimit":{"Amount":"10","Unit":"USD"},"TimeUnit":"MONTHLY","BudgetType":"COST"}' \
  --notifications-with-subscribers '[{"Notification":{"NotificationType":"ACTUAL","ComparisonOperator":"GREATER_THAN","Threshold":80},"Subscribers":[{"SubscriptionType":"EMAIL","Address":"you@example.com"}]}]'
```

Replace `you@example.com` with your address.

## Verify

```bash
aws sts get-caller-identity
```

The `Arn` in the output should contain `assumed-role`, not `user` or `root`. If it does, you're ready for the first lab.

## Every lab ends with cleanup

Each lab has a cleanup section. Run it. Most labs cost a few cents if you tear them down the same day, and real money if you leave a NAT gateway or a database running for a month.
