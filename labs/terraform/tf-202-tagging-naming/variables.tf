variable "org" {
  description = "Short organisation name, the first part of every resource name."
  type        = string
  default     = "acme"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,14}$", var.org))
    error_message = "org must be 2 to 15 lowercase letters or digits, starting with a letter."
  }
}

variable "project" {
  description = "Project name, the second part of every resource name."
  type        = string
  default     = "tf202"

  validation {
    condition     = can(regex("^[a-z][a-z0-9]{1,14}$", var.project))
    error_message = "project must be 2 to 15 lowercase letters or digits, starting with a letter."
  }
}

variable "environment" {
  description = "Deployment environment."
  type        = string

  validation {
    condition     = contains(["dev", "test", "prod"], var.environment)
    error_message = "environment must be one of dev, test or prod."
  }
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "us-east-1"
}

variable "required_tags" {
  description = "Tags every resource must carry. Owner and CostCenter must be set and not blank."
  type        = map(string)

  validation {
    condition = alltrue([
      for key in ["Owner", "CostCenter"] :
      try(length(trimspace(var.required_tags[key])) > 0, false)
    ])
    error_message = "required_tags must include non-blank Owner and CostCenter values."
  }

  validation {
    condition     = alltrue([for key in keys(var.required_tags) : !startswith(lower(key), "aws:")])
    error_message = "Tag keys must not start with aws:, that prefix is reserved by AWS."
  }
}
