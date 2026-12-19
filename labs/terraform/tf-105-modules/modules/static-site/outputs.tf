output "site_url" {
  description = "HTTPS URL of the site."
  value       = "https://${aws_cloudfront_distribution.site.domain_name}"
}

output "bucket_name" {
  description = "Name of the private bucket holding the site files."
  value       = aws_s3_bucket.site.id
}

output "distribution_id" {
  description = "CloudFront distribution ID, needed for cache invalidations."
  value       = aws_cloudfront_distribution.site.id
}
