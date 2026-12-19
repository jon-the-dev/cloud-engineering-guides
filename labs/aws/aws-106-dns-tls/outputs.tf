output "name_servers" {
  description = "Add these as NS records for zone_name at your parent domain's DNS provider."
  value       = aws_route53_zone.lab.name_servers
}

output "site_url" {
  description = "HTTPS URL of the site."
  value       = "https://${local.site_domain}"
}

output "certificate_arn" {
  description = "ARN of the ACM certificate in us-east-1."
  value       = aws_acm_certificate.site.arn
}

output "distribution_id" {
  description = "ID of the CloudFront distribution."
  value       = aws_cloudfront_distribution.site.id
}

output "bucket_domain_name" {
  description = "The bucket's own S3 endpoint, which should refuse direct requests."
  value       = aws_s3_bucket.site.bucket_regional_domain_name
}
