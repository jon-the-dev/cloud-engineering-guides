output "plan_role_arn" {
  description = "Read-only role for pull request and main branch plans."
  value       = aws_iam_role.plan.arn
}

output "apply_role_arns" {
  description = "Apply role per environment."
  value       = { for env, role in aws_iam_role.apply : env => role.arn }
}
