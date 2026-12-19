output "bucket" {
  description = "Bucket the role can read and write under reports/."
  value       = aws_s3_bucket.data.id
}

output "role_arn" {
  description = "ARN of the role to assume."
  value       = aws_iam_role.reports.arn
}

output "trusted_principal" {
  description = "The only principal allowed to assume the role."
  value       = data.aws_iam_session_context.current.issuer_arn
}

output "policy_json" {
  description = "The role's permission policy, for Access Analyzer."
  value       = data.aws_iam_policy_document.reports.json
}
