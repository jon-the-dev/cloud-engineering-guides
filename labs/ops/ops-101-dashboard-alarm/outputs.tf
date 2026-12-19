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
