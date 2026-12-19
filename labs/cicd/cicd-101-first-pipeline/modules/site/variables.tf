variable "environment" {
  type        = string
  description = "Environment name, used in resource names. Example: dev"
}

variable "content_dir" {
  type        = string
  description = "Directory of static files to upload to the bucket."
}
