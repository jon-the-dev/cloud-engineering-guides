variable "region" {
  description = "AWS region for the repository."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project name, used in the repository name and tags."
  type        = string
  default     = "hello-container"
}

variable "environment" {
  description = "Environment name, used in tags."
  type        = string
  default     = "dev"
}
