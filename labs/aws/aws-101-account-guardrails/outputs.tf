output "trail_name" {
  description = "Name of the CloudTrail trail."
  value       = aws_cloudtrail.main.name
}

output "trail_bucket" {
  description = "Bucket that receives CloudTrail log files."
  value       = aws_s3_bucket.trail.id
}

output "budget_name" {
  description = "Name of the monthly cost budget."
  value       = aws_budgets_budget.monthly.name
}
