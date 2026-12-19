output "repository_url" {
  description = "Push and pull images at this address."
  value       = aws_ecr_repository.app.repository_url
}

output "registry" {
  description = "Registry hostname to pass to docker login."
  value       = split("/", aws_ecr_repository.app.repository_url)[0]
}
