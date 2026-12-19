output "bucket_name" {
  description = "Name of the state bucket, for the backend block."
  value       = aws_s3_bucket.state.id
}
