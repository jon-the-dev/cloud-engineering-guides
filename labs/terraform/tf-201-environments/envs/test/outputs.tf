output "environment" {
  description = "Which environment this directory deploys."
  value       = local.environment
}

output "url" {
  description = "HTTPS address of the site."
  value       = module.site.url
}

output "bucket_name" {
  description = "Name of the private content bucket."
  value       = module.site.bucket_name
}
