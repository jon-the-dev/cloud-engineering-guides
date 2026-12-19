# The bucket and region are passed at init time:
#   terraform init -backend-config="bucket=<state bucket>" -backend-config="region=<bucket region>"
# The key is fixed here so this directory can only ever use its own state file.
terraform {
  backend "s3" {
    key          = "tf-201/test/terraform.tfstate"
    use_lockfile = true
    encrypt      = true
  }
}
