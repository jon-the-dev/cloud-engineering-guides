output "distribution_id" {
  description = "Pass this to the OPS-101 stack as distribution_id."
  value       = aws_cloudfront_distribution.site.id
}

output "site_url" {
  description = "Address of the site."
  value       = "https://${aws_cloudfront_distribution.site.domain_name}"
}

output "bucket_name" {
  description = "Bucket that holds the site's files."
  value       = aws_s3_bucket.site.id
}
