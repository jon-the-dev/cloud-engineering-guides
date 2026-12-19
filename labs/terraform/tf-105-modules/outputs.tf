output "site_url" {
  description = "HTTPS URL of the site."
  value       = module.site.site_url
}

output "bucket_name" {
  description = "Name of the private bucket holding the site files."
  value       = module.site.bucket_name
}

output "distribution_id" {
  description = "CloudFront distribution ID."
  value       = module.site.distribution_id
}
