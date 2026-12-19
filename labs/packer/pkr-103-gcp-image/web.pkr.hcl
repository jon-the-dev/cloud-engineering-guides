packer {
  required_version = ">= 1.11"

  required_plugins {
    googlecompute = {
      source  = "github.com/hashicorp/googlecompute"
      version = "~> 1.2"
    }
  }
}

variable "project_id" {
  type = string
}

variable "zone" {
  type    = string
  default = "us-central1-a"
}

variable "machine_type" {
  type    = string
  default = "e2-small"
}

locals {
  timestamp = formatdate("YYYYMMDD-hhmmss", timestamp())
}

source "googlecompute" "web" {
  project_id   = var.project_id
  zone         = var.zone
  machine_type = var.machine_type

  source_image_family     = "debian-12"
  source_image_project_id = ["debian-cloud"]

  image_name   = "pkr-103-nginx-${local.timestamp}"
  image_family = "pkr-103-nginx"

  # No external IP. Packer reaches port 22 through an IAP tunnel,
  # and the instance reaches the Debian mirrors through Cloud NAT.
  network          = "pkr-103"
  tags             = ["pkr-103-build"]
  omit_external_ip = true
  use_internal_ip  = true
  use_iap          = true
  ssh_username     = "packer"

  # The build needs no Google API access from inside the instance.
  disable_default_service_account = true

  image_labels = {
    project     = "cloud-engineering-labs"
    environment = "dev"
    lab         = "pkr-103"
  }
  labels = {
    project     = "cloud-engineering-labs"
    environment = "dev"
    lab         = "pkr-103"
  }
}

build {
  sources = ["source.googlecompute.web"]

  provisioner "shell" {
    inline = [
      "sudo apt-get -o DPkg::Lock::Timeout=120 update",
      "sudo DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 install -y nginx curl",
      "sudo systemctl enable nginx",
      "echo '<h1>Baked by Packer</h1>' | sudo tee /var/www/html/index.html",
    ]
  }

  # Smoke test. If nginx doesn't serve the page, the build fails and no image is made.
  provisioner "shell" {
    inline = [
      "sudo systemctl start nginx",
      "curl --fail --silent http://localhost/ | grep 'Baked by Packer'",
    ]
  }
}
