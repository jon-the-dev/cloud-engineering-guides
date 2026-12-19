variable "bucket_name" {
  description = "Globally unique name for the state bucket, for example mycompany-tfstate-dev-123456789012-us-east-1."
  type        = string
}

variable "region" {
  description = "AWS region for the bucket."
  type        = string
  default     = "us-east-1"
}

variable "allowed_principal_arns" {
  description = "Role ARNs (wildcards allowed) that may use the bucket. Everyone else is denied, including administrators. Empty list turns the allowlist off."
  type        = list(string)
  default     = []
}

variable "noncurrent_version_days" {
  description = "Days to keep old state versions before they expire."
  type        = number
  default     = 90
}
