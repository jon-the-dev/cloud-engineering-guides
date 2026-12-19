variable "region" {
  description = "Region for the S3 bucket. The certificate always goes in us-east-1."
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

variable "zone_name" {
  description = "Subdomain you own and will delegate to Route 53, such as labs.example.com."
  type        = string
}

variable "site_label" {
  description = "Host label for the site inside the zone. The site answers at <site_label>.<zone_name>."
  type        = string
  default     = "www"
}
