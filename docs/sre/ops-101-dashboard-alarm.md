# OPS-101: Dashboard and alarm as code

You put a CloudWatch dashboard and one alarm on a static website served by CloudFront, and wire the alarm to your email through SNS. All of it is Terraform, so the monitoring is reviewed, versioned and rebuilt the same way as the thing it watches.

## Objectives

- Create an SNS topic, an email subscription, a CloudWatch alarm and a dashboard with Terraform
- Choose alarm settings (period, datapoints, missing data) and say what each one prevents
- Test that an alarm reaches a human without breaking anything
- Find CloudFront metrics, which live in us-east-1 whatever region your site is in

## Prerequisites

- [Prerequisites](../getting-started/prerequisites.md): AWS CLI signed in with a role, Terraform
- A CloudFront distribution serving a site. Step 1 gives you one if you don't have it.
- Code: [`labs/ops/ops-101-dashboard-alarm`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/ops/ops-101-dashboard-alarm)

The lab assumes you can run `terraform init` and `apply`. TF-101 covers that.

For the ideas behind choosing what to alert on, read [Monitoring and alerting](./monitoring-alerting.md). This lab builds one alert of the kind that page recommends: a symptom users feel, with a runbook link.

## Cost

$0.00 in most accounts, and at most about $3.10 a month if left running. A standard CloudWatch alarm is $0.10 a month and the free tier covers ten. A dashboard is $3.00 a month and the first three are free. SNS doesn't charge for the first 1,000 email notifications a month. CloudFront's default metrics are free. Nothing bills by the hour.

Alarms and dashboards are cheap one at a time and add up across a real estate, so delete what nobody looks at.

## Steps

### 1. Get a distribution to watch

If you already have the static site on S3 and CloudFront from the Terraform track (TF-1xx), use its distribution ID and skip to step 2.

Otherwise deploy the copy that OPS-103 uses. From your clone of this repo:

```bash
cd labs/ops/ops-103-game-day
terraform init
terraform apply
```

CloudFront takes about five minutes to deploy. Leave this stack running through OPS-103. It costs nothing while idle.

Either way, put the distribution ID and the site's address in your shell and check the site answers:

```bash
DIST_ID=$(terraform output -raw distribution_id)
SITE_URL=$(terraform output -raw site_url)

curl --silent --output /dev/null --write-out '%{http_code}\n' "$SITE_URL"
```

You want `200`. If your own stack names its outputs differently, `aws cloudfront list-distributions --query 'DistributionList.Items[].{id:Id,domain:DomainName}'` lists them.

### 2. Start the monitoring stack

Monitoring gets its own directory and its own state. You'll change alarm thresholds far more often than you change the site, and you don't want a threshold tweak to plan against a CloudFront distribution.

```bash
mkdir -p ~/ops-lab/monitoring
cd ~/ops-lab/monitoring
```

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

# CloudFront is a global service. It publishes its metrics in us-east-1 only,
# so the alarm and dashboard live there whatever region your origin is in.
provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      Project     = var.project
      Environment = var.environment
      Lab         = "ops-101"
    }
  }
}
```

The region is fixed, not a variable, because there's only one right answer. CloudFront is a global service and reports all its metrics to us-east-1. An alarm on a CloudFront metric in any other region sits in `INSUFFICIENT_DATA` forever, and nothing tells you why.

Create `variables.tf`:

```hcl
variable "distribution_id" {
  description = "ID of the CloudFront distribution to watch, for example E1ABCDEF2GHIJK."
  type        = string
}

variable "alert_email" {
  description = "Address that receives alarm notifications."
  type        = string
}

variable "runbook_url" {
  description = "Link to the runbook for the 5xx alarm. OPS-102 replaces this with your own."
  type        = string
  default     = "https://github.com/jon-the-dev/cloud-engineering-guides/blob/main/labs/ops/ops-102-runbook/cloudfront-5xx.md"
}

variable "error_rate_threshold" {
  description = "Percentage of requests returning 5xx that counts as a bad minute."
  type        = number
  default     = 5
}

variable "project" {
  description = "Project name, used in resource names and tags."
  type        = string
  default     = "static-site"
}

variable "environment" {
  description = "Environment name, used in resource names and tags."
  type        = string
  default     = "dev"
}
```

### 3. Add the topic, the alarm and the dashboard

Create `main.tf`:

```hcl
locals {
  name = "${var.project}-${var.environment}"

  # CloudFront metrics always carry these two dimensions.
  cloudfront_dimensions = ["DistributionId", var.distribution_id, "Region", "Global"]
}

resource "aws_sns_topic" "alerts" {
  name = "${local.name}-alerts"
}

resource "aws_sns_topic_subscription" "email" {
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alert_email
}

resource "aws_cloudwatch_metric_alarm" "error_rate_5xx" {
  alarm_name        = "${local.name}-cloudfront-5xx"
  alarm_description = "More than ${var.error_rate_threshold}% of requests to distribution ${var.distribution_id} returned 5xx. Runbook: ${var.runbook_url}"

  namespace   = "AWS/CloudFront"
  metric_name = "5xxErrorRate"
  statistic   = "Average"
  period      = 60

  dimensions = {
    DistributionId = var.distribution_id
    Region         = "Global"
  }

  comparison_operator = "GreaterThanThreshold"
  threshold           = var.error_rate_threshold

  # Two bad minutes out of the last three. One bad minute alone doesn't page.
  evaluation_periods  = 3
  datapoints_to_alarm = 2

  # No requests means no datapoint. A quiet site is not a broken site.
  treat_missing_data = "notBreaching"

  alarm_actions = [aws_sns_topic.alerts.arn]
  ok_actions    = [aws_sns_topic.alerts.arn]
}

resource "aws_cloudwatch_dashboard" "site" {
  dashboard_name = local.name

  dashboard_body = jsonencode({
    widgets = [
      {
        type   = "alarm"
        x      = 0
        y      = 0
        width  = 24
        height = 2
        properties = {
          title  = "Alarms"
          alarms = [aws_cloudwatch_metric_alarm.error_rate_5xx.arn]
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 2
        width  = 12
        height = 6
        properties = {
          title  = "Requests per minute"
          region = "us-east-1"
          view   = "timeSeries"
          stat   = "Sum"
          period = 60
          metrics = [
            concat(["AWS/CloudFront", "Requests"], local.cloudfront_dimensions)
          ]
        }
      },
      {
        type   = "metric"
        x      = 12
        y      = 2
        width  = 12
        height = 6
        properties = {
          title  = "Error rate (%)"
          region = "us-east-1"
          view   = "timeSeries"
          stat   = "Average"
          period = 60
          metrics = [
            concat(["AWS/CloudFront", "5xxErrorRate"], local.cloudfront_dimensions),
            concat(["AWS/CloudFront", "4xxErrorRate"], local.cloudfront_dimensions)
          ]
          annotations = {
            horizontal = [
              {
                label = "5xx alarm threshold"
                value = var.error_rate_threshold
              }
            ]
          }
          yAxis = {
            left = {
              min = 0
              max = 100
            }
          }
        }
      },
      {
        type   = "metric"
        x      = 0
        y      = 8
        width  = 12
        height = 6
        properties = {
          title  = "Bytes downloaded per minute"
          region = "us-east-1"
          view   = "timeSeries"
          stat   = "Sum"
          period = 60
          metrics = [
            concat(["AWS/CloudFront", "BytesDownloaded"], local.cloudfront_dimensions)
          ]
        }
      }
    ]
  })
}
```

The alarm's settings are the part worth understanding.

The metric is `5xxErrorRate`, the percentage of requests that got a server error. It's a symptom: when it's high, visitors are looking at an error page. That makes it worth waking someone for, which a cause-style metric like CPU on some server is not.

`period = 60` with `evaluation_periods = 3` and `datapoints_to_alarm = 2` means "two bad minutes out of the last three". One bad minute doesn't fire it, so a single blip doesn't page anyone. Two do, so you hear about a real outage in two to three minutes. Loosen it and you'll be told late. Tighten it and you'll be told about nothing, often, until you stop reading the emails.

`treat_missing_data = "notBreaching"` covers quiet periods. CloudFront publishes no datapoint for a minute with no requests. The default would move the alarm to `INSUFFICIENT_DATA` every time traffic stops, which on a small site is most of the night.

`alarm_description` carries the runbook link. The description is included in the email, so the person who gets woken up has the next step in front of them. OPS-102 writes that runbook.

`ok_actions` sends a second email when the alarm clears, so you know it recovered without checking.

The dashboard puts the alarm's state at the top, then requests, error rates with the alarm threshold drawn on the graph, and bytes served. Its body is JSON built with `jsonencode`, so it can reference the alarm and your variables and can't drift from them.

Create `outputs.tf`:

```hcl
output "alarm_name" {
  description = "Name of the 5xx alarm."
  value       = aws_cloudwatch_metric_alarm.error_rate_5xx.alarm_name
}

output "dashboard_url" {
  description = "Console link to the dashboard."
  value       = "https://us-east-1.console.aws.amazon.com/cloudwatch/home?region=us-east-1#dashboards/dashboard/${aws_cloudwatch_dashboard.site.dashboard_name}"
}

output "sns_topic_arn" {
  description = "Topic the alarm publishes to."
  value       = aws_sns_topic.alerts.arn
}
```

### 4. Apply

Pass the two required values as environment variables so your email address doesn't end up in a committed file:

```bash
export TF_VAR_distribution_id="$DIST_ID"
export TF_VAR_alert_email="you@example.com"

terraform init
terraform apply
```

Use your real address. The plan should show four resources to add.

### 5. Confirm the subscription

SNS won't email an address until its owner agrees. Open the message from AWS Notifications titled "AWS Notification - Subscription Confirmation" and click the confirm link. Check the spam folder if it isn't there within a minute.

```bash
aws sns list-subscriptions-by-topic \
  --region us-east-1 \
  --topic-arn "$(terraform output -raw sns_topic_arn)" \
  --query 'Subscriptions[].SubscriptionArn'
```

A full ARN means it's confirmed. `PendingConfirmation` means it isn't, and alarms will fire into nothing. This is the most common reason an alarm "didn't work".

### 6. Send some traffic

A dashboard with no data teaches you nothing. Send a minute of requests:

```bash
for i in $(seq 1 30); do
  curl --silent --output /dev/null --write-out '%{http_code} ' "$SITE_URL"
  sleep 2
done; echo
```

CloudFront metrics arrive a few minutes late. Open the dashboard and wait for the requests graph to show the burst:

```bash
terraform output -raw dashboard_url
```

### 7. Test the alarm without breaking anything

You need to know the alarm reaches you before the day it matters. `set-alarm-state` forces the alarm into a state for one evaluation, which runs every action attached to it.

```bash
aws cloudwatch set-alarm-state \
  --region us-east-1 \
  --alarm-name "$(terraform output -raw alarm_name)" \
  --state-value ALARM \
  --state-reason "Testing the notification path"
```

Within a minute you should get an email with `ALARM` in the subject, containing the description and its runbook link. CloudWatch then re-evaluates the real metric, finds it healthy, and sets the alarm back to `OK`, which sends the second email.

This tests everything after the alarm: the action, the topic, the subscription, your inbox. It doesn't test whether the metric and threshold detect a real failure. OPS-103 does that by breaking the site.

## Verify

The alarm exists, is in `OK`, and has an action:

```bash
aws cloudwatch describe-alarms \
  --region us-east-1 \
  --alarm-names "$(terraform output -raw alarm_name)" \
  --query 'MetricAlarms[0].{state:StateValue,metric:MetricName,actions:AlarmActions}'
```

`state` should be `OK`, `metric` should be `5xxErrorRate`, and `actions` should hold your topic's ARN.

The test from step 7 is in the alarm's history:

```bash
aws cloudwatch describe-alarm-history \
  --region us-east-1 \
  --alarm-name "$(terraform output -raw alarm_name)" \
  --history-item-type StateUpdate \
  --query 'AlarmHistoryItems[].HistorySummary'
```

You should see a change from `OK` to `ALARM` and one back to `OK`. And you should have both emails. If the history shows the changes and no email came, the subscription isn't confirmed.

## Cleanup

Keep both stacks if you're going on to OPS-102 and OPS-103, and clean up at the end of OPS-103.

To remove the monitoring:

```bash
cd ~/ops-lab/monitoring
terraform destroy
```

To remove the site, if you deployed it in step 1:

```bash
cd path/to/cloud-engineering-guides/labs/ops/ops-103-game-day
terraform destroy
```

Destroying the distribution takes several minutes, because CloudFront has to disable it everywhere first.

## Going further

- The alarm is misleading at very low traffic: one failed request out of one is a 100% error rate. Rewrite it with metric math (`metric_query` blocks) so it only fires when the error rate is high and the request count is above a floor.
- Add a second alarm on `4xxErrorRate` or `TotalErrorRate`. Think about which 4xx responses are your problem and which are visitors mistyping URLs, and pick a threshold that tells them apart. OPS-103 shows why you'd want this.
- Add an SNS subscription with the `https` protocol pointing at a chat webhook, so alerts reach a channel and not one person's inbox.
- Turn on CloudFront's additional metrics for the distribution (they're billed per distribution) and add origin latency to the dashboard.
- Read [SLOs and error budgets](./slo-error-budgets.md) and write down an availability SLO for this site. Would this alarm fire before the monthly budget is gone?
