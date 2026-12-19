variable "name" {
  description = "Name prefix for the bucket and CloudFront resources, for example myapp-dev."
  type        = string
}

variable "content_dir" {
  description = "Directory of files to upload to the bucket."
  type        = string
}

variable "price_class" {
  description = "CloudFront price class. PriceClass_100 serves from the cheapest edge locations."
  type        = string
  default     = "PriceClass_100"

  validation {
    condition     = contains(["PriceClass_100", "PriceClass_200", "PriceClass_All"], var.price_class)
    error_message = "price_class must be PriceClass_100, PriceClass_200 or PriceClass_All."
  }
}

variable "force_destroy" {
  description = "Let terraform destroy delete the bucket even when it holds objects."
  type        = bool
  default     = false
}

variable "versioning_enabled" {
  description = "Keep old versions of every object in the bucket."
  type        = bool
  default     = false
}

variable "security_headers_enabled" {
  description = "Attach the AWS managed security headers policy to the distribution."
  type        = bool
  default     = false
}
