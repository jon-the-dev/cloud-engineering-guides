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
