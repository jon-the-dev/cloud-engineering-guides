output "url" {
  description = "HTTPS address of the site."
  value       = module.site.url
}

output "bucket_name" {
  description = "Name of the private bucket that holds the site."
  value       = module.site.bucket_name
}
