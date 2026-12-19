# PKR-102: Bake an Azure image with Packer

You build an Azure VM image with nginx already installed and publish it as an image version in an Azure Compute Gallery. It's the same job as [PKR-101](./Packer.md) on a different cloud: Packer starts a temporary VM, runs your install steps, captures the disk and deletes the VM. What changes is where the image lives, how the VM has to be prepared before capture, and how Packer reaches it.

[Immutable infrastructure](./Immutable.md) covers why you'd bake images at all.

## Objectives

- Create the gallery and image definition that an Azure image version lives in
- Write an `azure-arm` template that signs in with your Azure CLI session
- Generalize a Linux VM with `waagent` before it's captured
- Limit SSH access to the build VM to your own address
- Delete an image version, its definition and its gallery

## Prerequisites

- [PKR-101: Bake an AMI with Packer](./Packer.md). This lab assumes you know the `packer` block, `init`, `fmt` and `validate`.
- [Packer](https://developer.hashicorp.com/packer/install) 1.11 or newer (`packer version`)
- An Azure subscription you can experiment in. The site's [prerequisites](../getting-started/prerequisites.md) page only sets up AWS, so the Azure setup is here.
- The [Azure CLI](https://learn.microsoft.com/en-us/cli/azure/install-azure-cli) (`az version`)
- Code: [`labs/packer/pkr-102-azure-image`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/packer/pkr-102-azure-image)

Sign in and check which subscription is active:

```bash
az login
az account show --query '{subscription:name, id:id, user:user.name}' --output table
```

If the wrong subscription shows, switch with `az account set --subscription "<name or id>"`. Packer builds in whichever one is marked as the default.

Your account needs the Contributor role on the subscription, because Packer creates and deletes a resource group during the build. Owner works too.

## Cost

Under $0.05 if you clean up the same day. The build runs a `Standard_B2s` VM ($0.0416 an hour in East US) with a Standard public IP ($0.005 an hour) for roughly fifteen minutes.

The gallery and the image definition are free. The image version is stored and billed like a disk snapshot, $0.05 per GB-month on standard storage, for each region you replicate it to. The Ubuntu base disk is 30 GB, so one forgotten version in one region costs at most $1.50 a month and usually much less, since you pay for the blocks in use. Versions pile up the same way AMIs do.

## Steps

### 1. Create the gallery and image definition

An AMI is a single object. An Azure gallery image is three nested ones:

| Resource | What it is |
| --- | --- |
| Gallery | A container for image definitions, and the level where you share images with other subscriptions |
| Image definition | The description of one kind of image: OS type, generation, security type, and a publisher/offer/SKU name you make up |
| Image version | The actual disk content, numbered `major.minor.patch`, replicated to one or more regions |

Packer creates only the image version. The resource group, gallery and definition have to exist first, so create them with the CLI:

```bash
az group create \
  --name rg-pkr-102 \
  --location eastus \
  --tags Project=cloud-engineering-labs Environment=dev Lab=pkr-102

az sig create \
  --resource-group rg-pkr-102 \
  --gallery-name gal_pkr_102 \
  --location eastus \
  --tags Project=cloud-engineering-labs Environment=dev Lab=pkr-102

az sig image-definition create \
  --resource-group rg-pkr-102 \
  --gallery-name gal_pkr_102 \
  --gallery-image-definition nginx-ubuntu-2404 \
  --publisher cloud-engineering-labs \
  --offer nginx \
  --sku ubuntu-2404 \
  --os-type Linux \
  --os-state Generalized \
  --hyper-v-generation V2 \
  --features SecurityType=TrustedLaunch \
  --tags Project=cloud-engineering-labs Environment=dev Lab=pkr-102
```

`sig` stands for Shared Image Gallery, the old name for Azure Compute Gallery. The CLI and the Packer plugin both still use it. Gallery names can't contain hyphens, which is why this one is `gal_pkr_102`.

Three of the definition's flags have to match what Packer builds, or the publish step at the end of the build is rejected. `--os-state Generalized` says versions of this image have had their machine identity removed (step 2 does that). `--hyper-v-generation V2` matches the Ubuntu 24.04 `server` image, which is Generation 2. `SecurityType=TrustedLaunch` says the versions come from a Trusted Launch VM, with Secure Boot and a virtual TPM, and can only create Trusted Launch VMs.

A gallery is the current recommended target. The older option is a managed image: a single standalone resource, no versions, no replication, and it can't be captured from a Trusted Launch VM. The plugin still supports it through `managed_image_name`, and you'll see it in a lot of existing templates.

### 2. Write the template

Make a directory and create `web.pkr.hcl` in it:

```bash
mkdir golden-image-azure
cd golden-image-azure
```

```hcl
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
```

The `packer` block works as it did in PKR-101, with the Azure plugin in place of the Amazon one. The rest is where Azure differs.

`use_azure_cli_auth = true` makes the plugin use your `az login` session, including its default subscription and tenant. Nothing secret goes in the template or the environment. A pipeline has no interactive login, so it would use a service principal with OIDC instead, which the plugin also supports.

The base image is named by publisher, offer and SKU instead of found with a filter. Azure Marketplace images have stable names, and leaving `image_version` unset means `latest`, so each build picks up Canonical's newest 24.04 image. For 24.04 the SKU `server` is the x86 Generation 2 image; `server-gen1` and `server-arm64` are the other two.

The three security settings make the build VM a Trusted Launch VM, matching the image definition from step 1. If the two disagree, the build runs all the way through provisioning and then fails at the publish step.

`temp_resource_group_name` names the resource group Packer creates for the build VM, its disk, network interface, virtual network and public IP. Without it the name is random (`pkr-Resource-Group-` plus a suffix). A fixed name makes it easy to check afterward that the group is gone.

`shared_image_gallery_destination` points at the gallery and definition from step 1 and sets the version number. Version numbers can't be reused, so a second build needs `-var image_version=1.0.1`. Each `target_region` block is a region the version is replicated to, and the build region has to be one of them.

`azure_tags` is applied to every resource the build creates, including the temporary resource group and the finished image version. There's no separate setting for run tags and image tags as there is on AWS.

The first two provisioners are PKR-101's with `apt` in place of `dnf`. `cloud-init status --wait` is there because Ubuntu's first-boot setup may still hold the package lock when Packer connects, and `apt-get` fails if it does. The smoke test is unchanged: a non-zero exit fails the build, and nothing is published.

The third provisioner has no AWS equivalent in PKR-101. A running Azure VM carries its own identity: SSH host keys, the admin account Packer created (named `packer`), a hostname, cached DHCP leases and the Azure agent's provisioning state. Azure expects you to strip that out before capture so that each VM created from the image gets provisioned fresh with its own keys and user. That's what "generalized" means. `waagent -deprovision+user` does the stripping and deletes the `packer` account, and `-force` skips the confirmation prompt. It has to run last because Packer can't log in again once its user is gone. The `execute_command` line runs the script under `sudo`, and the form shown is the one in the plugin's documentation.

### 3. Decide who can reach the build VM

PKR-101 connected through SSM with no inbound port open. The `azure-arm` builder has no equivalent. By default it gives the build VM a public IP address, creates a network security group that allows port 22 from any address, and connects over SSH with a key it generates for that one build. The VM exists for a few minutes and accepts only that key, but it's on the internet for those minutes and will see login attempts.

`allowed_inbound_ip_addresses` narrows the rule to the addresses you list. Find your public address and pass it in when you validate and build:

```bash
MY_IP=$(curl --silent https://checkip.amazonaws.com)
echo "$MY_IP"
```

The remaining steps pass `-var "allowed_inbound_ip_addresses=[\"$MY_IP\"]"`. Leave the variable off and the build still works, with SSH open to everyone.

This narrows the exposure. It doesn't remove the public IP. For a build with no public address at all, you'd run Packer from a machine inside an existing virtual network and set `virtual_network_name`, which makes Packer connect to the VM's private address.

### 4. Initialize and validate

```bash
packer init .
packer fmt .
packer validate -var "allowed_inbound_ip_addresses=[\"$MY_IP\"]" .
```

`init` should report that it installed a `github.com/hashicorp/azure` plugin at version 2.6 or later, and `validate` should print `The configuration is valid.` As on AWS, `validate` doesn't call Azure, so it can't tell you that the gallery is missing or that the definition's security type doesn't match.

### 5. Build

```bash
packer build -var "allowed_inbound_ip_addresses=[\"$MY_IP\"]" .
```

Expect ten to twenty minutes. Provisioning is quick; most of the wait is Azure creating the image version in the gallery, and the log is quiet while it does.

In order, you should see Packer create the `rg-pkr-102-build` resource group, deploy the VM into it, get its public IP and connect over SSH, run the three provisioners (the `apt` output, the page's HTML from the smoke test, then the `waagent` warnings about deleting the user), power off and generalize the VM, publish to the gallery, and delete the temporary resource group.

The last lines describe the artifact:

```text
==> Builds finished. The artifacts of successful builds are:
--> azure-arm.web: Azure.ResourceManagement.VMImage:

OSType: Linux
ManagedImageSharedImageGalleryId: /subscriptions/<your-subscription-id>/resourceGroups/rg-pkr-102/providers/Microsoft.Compute/galleries/gal_pkr_102/images/nginx-ubuntu-2404/versions/1.0.0
SharedImageGalleryResourceGroup: rg-pkr-102
SharedImageGalleryName: gal_pkr_102
SharedImageGalleryImageName: nginx-ubuntu-2404
SharedImageGalleryImageVersion: 1.0.0
SharedImageGalleryReplicatedRegions: eastus
```

The long ID on the second line is what you'd give to `az vm create --image` or a Terraform `source_image_id`.

If the build stalls at "Waiting for SSH" and times out, your public address probably isn't the one in the allow list. A VPN or a network with more than one outbound address will do that. If it fails immediately with an authorization error, check `az account show` and your role on the subscription.

## Verify

List the versions in the image definition:

```bash
az sig image-version list \
  --resource-group rg-pkr-102 \
  --gallery-name gal_pkr_102 \
  --gallery-image-definition nginx-ubuntu-2404 \
  --query '[].{version:name, state:provisioningState, lab:tags.Lab, regions:publishingProfile.targetRegions[].name | join(`, `, @)}' \
  --output table
```

You should see one row: version `1.0.0`, state `Succeeded`, lab `pkr-102` and the region East US.

Confirm the temporary resource group is gone:

```bash
az group exists --name rg-pkr-102-build
```

It should print `false`.

## Cleanup

The three gallery resources delete from the inside out. A definition can't be deleted while it has versions, and a gallery can't be deleted while it has definitions. If you built more than one version, delete each of them.

```bash
az sig image-version delete \
  --resource-group rg-pkr-102 \
  --gallery-name gal_pkr_102 \
  --gallery-image-definition nginx-ubuntu-2404 \
  --gallery-image-version 1.0.0

az sig image-definition delete \
  --resource-group rg-pkr-102 \
  --gallery-name gal_pkr_102 \
  --gallery-image-definition nginx-ubuntu-2404

az sig delete \
  --resource-group rg-pkr-102 \
  --gallery-name gal_pkr_102

az group delete --name rg-pkr-102 --yes
```

Check that both resource groups are gone:

```bash
az group exists --name rg-pkr-102
az group exists --name rg-pkr-102-build
```

Both should print `false`.

If a build was interrupted, Packer may not have deleted its temporary group, and that group holds a running VM and a public IP that bill by the hour. Delete it yourself:

```bash
az group delete --name rg-pkr-102-build --yes
```

As a last check, list every resource group carrying this lab's tag. The result should be an empty list.

```bash
az group list --query "[?tags.Lab=='pkr-102'].name"
```

## Going further

- Create a VM from the image with `az vm create --image <image version ID> --security-type TrustedLaunch`, open port 80 to your address, and curl it. Notice that you choose the admin username at creation time, because the image has none. Then delete the VM.
- Break the smoke test on purpose (grep for text the page doesn't contain), run the build, and confirm that no image version was published and that `rg-pkr-102-build` was still deleted.
- Remove the deprovision provisioner, build version `1.0.1`, and create a VM from it. Compare what happens with a VM from `1.0.0`.
- Add a second `target_region` block and watch what it does to build time and storage cost.
- Set `shared_gallery_image_version_end_of_life_date`, and write down a retention rule: how many versions do you keep, and what deletes the rest?
- Change the image definition and template to `TrustedLaunchSupported` and find out what else has to change for the build to publish. Which kind of definition would you want for a fleet that still has Generation 2 VMs without Trusted Launch?
- Replace the Azure CLI login with a service principal that signs in through GitHub Actions OIDC, using the plugin's `oidc_request_token` and `oidc_request_url` settings.
