output "url" {
  description = "HTTPS address of the site."
  value       = "https://${aws_cloudfront_distribution.site.domain_name}"
}

output "bucket_name" {
  description = "Name of the private content bucket."
  value       = aws_s3_bucket.site.id
}

output "distribution_id" {
  description = "CloudFront distribution ID, used for cache invalidations."
  value       = aws_cloudfront_distribution.site.id
}

output "bucket_tags" {
  description = "All tags on the bucket, including those set by provider default_tags."
  value       = aws_s3_bucket.site.tags_all
}
