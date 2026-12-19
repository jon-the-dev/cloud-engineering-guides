# Do not copy this. It is here so you can see what ends up in state when you do it the old way.
provider "aws" {
  region = "us-east-1"
}

resource "random_password" "db" {
  length  = 32
  special = false
}

resource "aws_ssm_parameter" "db_password" {
  name  = "/tf205-insecure/dev/db-password"
  type  = "SecureString"
  value = random_password.db.result
}

output "db_password" {
  value     = random_password.db.result
  sensitive = true
}
