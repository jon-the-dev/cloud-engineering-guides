variable "region" {
  description = "Region to create the bucket in."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Value of the Project tag and the prefix for resource names."
  type        = string
  default     = "aws-labs"
}

variable "environment" {
  description = "Value of the Environment tag."
  type        = string
  default     = "lab"
}
