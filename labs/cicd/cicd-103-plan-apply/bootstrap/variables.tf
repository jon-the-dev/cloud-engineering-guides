variable "region" {
  type        = string
  description = "AWS region."
  default     = "us-east-1"
}

variable "github_repo" {
  type        = string
  description = "Repository allowed to deploy, as owner/name. Example: octocat/cicd-lab"

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$", var.github_repo))
    error_message = "github_repo must look like owner/name."
  }
}

variable "state_bucket" {
  type        = string
  description = "Name of the S3 bucket that holds Terraform state."
}
