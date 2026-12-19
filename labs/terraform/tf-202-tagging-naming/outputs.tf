output "bucket_name" {
  description = "Name of the content bucket, built from the naming convention."
  value       = module.site.bucket_name
}

output "url" {
  description = "HTTPS address of the site."
  value       = module.site.url
}

output "tags" {
  description = "The tags applied to every resource through default_tags."
  value       = local.tags
}
