output "asg_name" {
  description = "Name of the Auto Scaling group."
  value       = aws_autoscaling_group.web.name
}

output "launch_template_version" {
  description = "Launch template version the group launches from."
  value       = aws_launch_template.web.latest_version
}

output "ami_id" {
  description = "AL2023 arm64 AMI resolved from the public SSM parameter."
  value       = aws_launch_template.web.image_id
}
