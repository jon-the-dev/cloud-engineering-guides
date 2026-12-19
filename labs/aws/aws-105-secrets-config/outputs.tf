output "function_name" {
  description = "Name of the Lambda function that reads the parameter."
  value       = aws_lambda_function.reader.function_name
}

output "role_arn" {
  description = "ARN of the function's execution role."
  value       = aws_iam_role.function.arn
}

output "parameter_arn" {
  description = "The one parameter ARN the role may read."
  value       = local.parameter_arn
}
