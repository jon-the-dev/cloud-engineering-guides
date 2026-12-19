variable "fault" {
  description = "Fault to inject: none, edge-5xx or origin-denied."
  type        = string
  default     = "none"

  validation {
    condition     = contains(["none", "edge-5xx", "origin-denied"], var.fault)
    error_message = "fault must be none, edge-5xx or origin-denied."
  }
}

variable "region" {
  description = "AWS region for the S3 bucket."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project name, used in resource names and tags."
  type        = string
  default     = "game-day"
}

variable "environment" {
  description = "Environment name, used in resource names and tags."
  type        = string
  default     = "dev"
}
