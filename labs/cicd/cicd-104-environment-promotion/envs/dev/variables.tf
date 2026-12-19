variable "region" {
  type        = string
  description = "AWS region for the environment."
  default     = "us-east-1"
}

variable "git_sha" {
  type        = string
  description = "Commit being deployed. The pipeline sets this."
  default     = "local"
}
