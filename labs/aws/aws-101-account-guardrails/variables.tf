variable "region" {
  description = "Region for the trail's home and the log bucket."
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

variable "alert_email" {
  description = "Address that receives budget alerts. Set it with TF_VAR_alert_email."
  type        = string
}

variable "monthly_budget_usd" {
  description = "Monthly spend, in US dollars, that the budget alerts against."
  type        = number
  default     = 10
}

variable "log_retention_days" {
  description = "Days to keep CloudTrail log files before S3 deletes them."
  type        = number
  default     = 90
}
