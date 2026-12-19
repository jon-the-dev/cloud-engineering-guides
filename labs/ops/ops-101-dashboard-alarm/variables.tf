variable "distribution_id" {
  description = "ID of the CloudFront distribution to watch, for example E1ABCDEF2GHIJK."
  type        = string
}

variable "alert_email" {
  description = "Address that receives alarm notifications."
  type        = string
}

variable "runbook_url" {
  description = "Link to the runbook for the 5xx alarm. OPS-102 replaces this with your own."
  type        = string
  default     = "https://github.com/jon-the-dev/cloud-engineering-guides/blob/main/labs/ops/ops-102-runbook/cloudfront-5xx.md"
}

variable "error_rate_threshold" {
  description = "Percentage of requests returning 5xx that counts as a bad minute."
  type        = number
  default     = 5
}

variable "project" {
  description = "Project name, used in resource names and tags."
  type        = string
  default     = "static-site"
}

variable "environment" {
  description = "Environment name, used in resource names and tags."
  type        = string
  default     = "dev"
}
