variable "region" {
  description = "Region the aws-103 VPC lives in."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Value of the Project tag."
  type        = string
  default     = "aws-labs"
}

variable "environment" {
  description = "Value of the Environment tag."
  type        = string
  default     = "lab"
}

variable "vpc_name" {
  description = "Name tag of the VPC built in aws-103."
  type        = string
  default     = "aws-103-vpc"
}

variable "instance_type" {
  description = "Graviton (arm64) instance type. Must match the AMI architecture."
  type        = string
  default     = "t4g.micro"
}

variable "page_message" {
  description = "Text the user data script writes into the web page."
  type        = string
  default     = "Hello from launch template version 1"
}
