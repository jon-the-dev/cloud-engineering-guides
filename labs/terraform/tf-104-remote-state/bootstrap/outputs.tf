output "bucket_name" {
  description = "Name of the state bucket. Feed this to the backend configuration."
  value       = aws_s3_bucket.state.id
}

output "region" {
  description = "Region the state bucket lives in."
  value       = var.region
}
