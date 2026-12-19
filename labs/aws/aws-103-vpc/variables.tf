variable "region" {
  description = "Region to build the VPC in."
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

variable "vpc_cidr" {
  description = "CIDR block for the VPC. Each subnet takes a /24 out of it."
  type        = string
  default     = "10.0.0.0/16"
}

variable "enable_nat_gateway" {
  description = "Create one NAT gateway so private subnets can reach the internet. Bills hourly."
  type        = bool
  default     = false
}
