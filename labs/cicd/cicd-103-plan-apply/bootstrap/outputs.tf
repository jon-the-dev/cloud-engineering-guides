output "plan_role_arn" {
  description = "Read-only role for pull request plans."
  value       = aws_iam_role.plan.arn
}

output "apply_role_arn" {
  description = "Role that applies changes from the main branch."
  value       = aws_iam_role.apply.arn
}
