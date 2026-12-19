source "azure-arm" "web" {
  # Uses the account you signed in to with `az login`.
  use_azure_cli_auth = true
  subscription_id    = var.azure_subscription_id

  location = var.azure_location
  vm_size  = var.azure_vm_size

  os_type         = "Linux"
  image_publisher = "Canonical"
  image_offer     = "ubuntu-24_04-lts"
  image_sku       = "server"

  # Matches the Trusted Launch image definition PKR-102 created.
  security_type       = "TrustedLaunch"
  secure_boot_enabled = true
  vtpm_enabled        = true

  # Builder defaults for the connection: a temporary resource group, a public
  # IP and SSH open to any address for the length of the build. PKR-102 shows
  # how to restrict it.

  # The gallery and image definition must already exist. Packer creates only
  # the image version.
  shared_image_gallery_destination {
    resource_group = var.azure_resource_group
    gallery_name   = var.azure_gallery_name
    image_name     = var.azure_image_definition
    image_version  = local.azure_image_version

    target_region {
      name = var.azure_location
    }
  }

  azure_tags = local.tags
}
