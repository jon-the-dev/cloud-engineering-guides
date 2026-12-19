output "vpc_id" {
  description = "ID of the VPC."
  value       = aws_vpc.main.id
}

output "public_subnet_ids" {
  description = "Public subnet IDs, one per AZ."
  value       = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  description = "Private subnet IDs, one per AZ."
  value       = aws_subnet.private[*].id
}

output "web_security_group_id" {
  description = "Security group for the public entry point."
  value       = aws_security_group.web.id
}

output "app_security_group_id" {
  description = "Security group for application servers."
  value       = aws_security_group.app.id
}

output "db_security_group_id" {
  description = "Security group for the database."
  value       = aws_security_group.db.id
}
