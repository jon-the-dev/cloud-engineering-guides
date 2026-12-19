variable "region" {
  description = "Region the parameter and function live in."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Value of the Project tag."
  type        = string
  default     = "aws-labs"
}

variable "environment" {
  description = "Value of the Environment tag and part of the parameter path."
  type        = string
  default     = "dev"
}

variable "parameter_name" {
  description = "Name of the SecureString parameter you created with the CLI. Terraform never reads its value."
  type        = string
  default     = "/aws-labs/dev/db-password"
}
