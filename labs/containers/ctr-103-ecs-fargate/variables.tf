variable "region" {
  description = "AWS region to deploy into."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project name, used in resource names and tags."
  type        = string
  default     = "hello-container"
}

variable "environment" {
  description = "Environment name, used in resource names and tags."
  type        = string
  default     = "dev"
}

variable "image" {
  description = "Full image URI including the tag, for example 111122223333.dkr.ecr.us-east-1.amazonaws.com/hello-container:3f2a9c1."
  type        = string
}

variable "allowed_cidr" {
  description = "CIDR allowed to reach the container port. Use your own address with /32."
  type        = string
}

variable "container_port" {
  description = "Port the container listens on."
  type        = number
  default     = 3000
}
