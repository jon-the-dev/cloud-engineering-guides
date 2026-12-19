output "apply_role_arn" {
  description = "Role that workflows on main can assume."
  value       = aws_iam_role.apply.arn
}
