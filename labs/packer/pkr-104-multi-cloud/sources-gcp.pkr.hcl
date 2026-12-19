source "googlecompute" "web" {
  # Uses Application Default Credentials from
  # `gcloud auth application-default login`.
  project_id = var.gcp_project_id
  zone       = var.gcp_zone

  machine_type            = "e2-small"
  source_image_family     = "debian-12"
  source_image_project_id = ["debian-cloud"]

  # Builder defaults: the default network, an external IP and SSH on port 22.
  # PKR-103 tightens this.
  ssh_username = "packer"

  image_name   = "pkr-104-nginx-${local.timestamp}"
  image_family = "pkr-104-nginx"
  image_labels = local.gcp_labels
  labels       = local.gcp_labels
}
