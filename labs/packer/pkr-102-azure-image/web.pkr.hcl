packer {
  required_version = ">= 1.11"

  required_plugins {
    azure = {
      source  = "github.com/hashicorp/azure"
      version = "~> 2.6"
    }
  }
}

variable "location" {
  type    = string
  default = "eastus"
}

variable "vm_size" {
  type    = string
  default = "Standard_B2s"
}

variable "image_version" {
  type    = string
  default = "1.0.0"
}

# Addresses allowed to reach the build VM over SSH. Empty means any address.
variable "allowed_inbound_ip_addresses" {
  type    = list(string)
  default = []
}

source "azure-arm" "web" {
  # Use the account and subscription from `az login`. No service principal secret.
  use_azure_cli_auth = true

  location = var.location
  vm_size  = var.vm_size

  os_type         = "Linux"
  image_publisher = "Canonical"
  image_offer     = "ubuntu-24_04-lts"
  image_sku       = "server"

  security_type       = "TrustedLaunch"
  secure_boot_enabled = true
  vtpm_enabled        = true

  # Packer creates this resource group for the build VM and deletes it afterward.
  temp_resource_group_name = "rg-pkr-102-build"

  # The build VM gets a public IP and Packer connects to it over SSH.
  allowed_inbound_ip_addresses = var.allowed_inbound_ip_addresses

  # These must exist before the build. Packer creates only the image version.
  shared_image_gallery_destination {
    resource_group = "rg-pkr-102"
    gallery_name   = "gal_pkr_102"
    image_name     = "nginx-ubuntu-2404"
    image_version  = var.image_version

    target_region {
      name = var.location
    }
  }

  azure_tags = {
    Project     = "cloud-engineering-labs"
    Environment = "dev"
    Lab         = "pkr-102"
  }
}

build {
  sources = ["source.azure-arm.web"]

  provisioner "shell" {
    inline = [
      "cloud-init status --wait",
      "sudo apt-get update",
      "sudo DEBIAN_FRONTEND=noninteractive apt-get install -y nginx",
      "sudo systemctl enable nginx",
      "echo '<h1>Baked by Packer</h1>' | sudo tee /var/www/html/index.html",
    ]
  }

  # Smoke test. If nginx doesn't serve the page, the build fails and no image version is made.
  provisioner "shell" {
    inline = [
      "sudo systemctl start nginx",
      "curl --fail --silent http://localhost/ | grep 'Baked by Packer'",
    ]
  }

  # Generalize the VM. This must be the last provisioner.
  provisioner "shell" {
    execute_command = "chmod +x {{ .Path }}; {{ .Vars }} sudo -E sh '{{ .Path }}'"
    inline_shebang  = "/bin/sh -x"
    inline = [
      "/usr/sbin/waagent -force -deprovision+user && export HISTSIZE=0 && sync",
    ]
  }
}
