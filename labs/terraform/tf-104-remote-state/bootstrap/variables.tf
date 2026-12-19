variable "region" {
  description = "AWS region for the state bucket."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Prefix for the bucket name and the Project tag."
  type        = string
  default     = "labs-tf104"
}
