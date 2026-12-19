output "db_password_parameter" {
  description = "Where applications read the password from. This is a name, not the secret."
  value       = aws_ssm_parameter.db_password.name
}
