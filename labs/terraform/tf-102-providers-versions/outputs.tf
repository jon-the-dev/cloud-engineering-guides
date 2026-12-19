output "bucket_name" {
  description = "Name of the bucket."
  value       = aws_s3_bucket.this.id
}

output "bucket_tags_all" {
  description = "Every tag on the bucket, including the ones default_tags added."
  value       = aws_s3_bucket.this.tags_all
}
