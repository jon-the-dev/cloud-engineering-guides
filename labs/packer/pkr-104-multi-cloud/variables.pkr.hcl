variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "azure_subscription_id" {
  type        = string
  description = "Subscription that holds the gallery. Find it with: az account show --query id"
}

variable "azure_location" {
  type    = string
  default = "eastus"
}

variable "azure_vm_size" {
  type    = string
  default = "Standard_B2s"
}

variable "azure_resource_group" {
  type        = string
  description = "Resource group of the Azure Compute Gallery from PKR-102"
}

variable "azure_gallery_name" {
  type        = string
  description = "Azure Compute Gallery from PKR-102"
}

variable "azure_image_definition" {
  type        = string
  description = "Image definition in the gallery that new versions are published under"
}

variable "gcp_project_id" {
  type = string
}

variable "gcp_zone" {
  type    = string
  default = "us-central1-a"
}

locals {
  now       = timestamp()
  timestamp = formatdate("YYYYMMDD-hhmmss", local.now)

  # Gallery versions must be three integers. This gives 2026.1219.93000 for
  # a build at 09:30:00 on 19 December 2026.
  azure_image_version = format(
    "%d.%d.%d",
    parseint(formatdate("YYYY", local.now), 10),
    parseint(formatdate("MMDD", local.now), 10),
    parseint(formatdate("hhmmss", local.now), 10),
  )

  tags = {
    Name        = "pkr-104-nginx"
    Project     = "cloud-engineering-labs"
    Environment = "dev"
    Lab         = "pkr-104"
  }

  # GCP label keys and values must be lowercase.
  gcp_labels = {
    project     = "cloud-engineering-labs"
    environment = "dev"
    lab         = "pkr-104"
  }
}
