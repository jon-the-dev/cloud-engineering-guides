variable "project" {
  description = "Project name, used in parameter paths and the Project tag."
  type        = string
  default     = "tf205"
}

variable "environment" {
  description = "Deployment environment."
  type        = string
  default     = "dev"

  validation {
    condition     = contains(["dev", "test", "prod"], var.environment)
    error_message = "environment must be one of dev, test or prod."
  }
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "us-east-1"
}

variable "db_password_version" {
  description = "Bump this number to generate and store a new password."
  type        = number
  default     = 1
}
