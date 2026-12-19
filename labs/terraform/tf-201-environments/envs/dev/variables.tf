variable "project" {
  description = "Project name, used in resource names and the Project tag."
  type        = string
  default     = "tf201"
}

variable "region" {
  description = "AWS region for the environment."
  type        = string
  default     = "us-east-1"
}

variable "allowed_account_ids" {
  description = "Account IDs this environment may run against. Null disables the check."
  type        = list(string)
  default     = null
}

variable "deploy_role_arn" {
  description = "Role to assume in the target account. Null uses the credentials as they are."
  type        = string
  default     = null
}

variable "price_class" {
  description = "CloudFront price class."
  type        = string
}

variable "force_destroy" {
  description = "Allow destroying the bucket while it still holds objects."
  type        = bool
}

variable "versioning_enabled" {
  description = "Keep old versions of every object."
  type        = bool
}

variable "security_headers_enabled" {
  description = "Attach the managed security headers policy."
  type        = bool
}
