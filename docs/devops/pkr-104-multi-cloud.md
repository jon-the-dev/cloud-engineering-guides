# PKR-104: One template, three clouds

You put the AWS, Azure and Google Cloud sources from the last three labs into one Packer project and build the same nginx image on all of them with a single `build` block. One install script, one smoke test, one command, and one JSON file at the end that lists every image the run produced.

You don't need all three clouds. Step 6 shows how to build on only the ones you have an account for, and every step before it works with no cloud account at all. Verify and Cleanup are split by cloud so you can skip the parts that don't apply.

## Objectives

- Split a Packer project across several files and explain how Packer loads them
- Build from three sources in one `build` block with a shared provisioning script
- Run a provisioner for one source only with `only` and `except`
- Build a subset of sources with `packer build -only`
- Record every artifact in one file with the `manifest` post-processor and read it with `jq`
- Keep account-specific values in a variable file that never reaches git

## Prerequisites

- [PKR-101: Bake an AMI with Packer](./Packer.md), [PKR-102: Bake an Azure image with Packer](./pkr-102-azure-image.md) and [PKR-103: Bake a Google Cloud image with Packer](./pkr-103-gcp-image.md). Do the ones for the clouds you plan to build on. This lab doesn't repeat how each builder works or how to sign in.
- [Packer](https://developer.hashicorp.com/packer/install) 1.11 or newer (`packer version`)
- [`jq`](https://jqlang.org/download/) (`jq --version`)
- Code: [`labs/packer/pkr-104-multi-cloud`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/packer/pkr-104-multi-cloud)

Each cloud needs what its own lab needed:

- For AWS, the AWS CLI signed in with a role, the Session Manager plugin, and a default VPC in us-east-1.
- For Azure, `az login` done, and the gallery `gal_pkr_102` with the image definition `nginx-ubuntu-2404` in the resource group `rg-pkr-102`. PKR-102's cleanup deletes them, so if you finished that lab, run its step 1 again.
- For Google Cloud, `gcloud auth application-default login` done, the Compute Engine API enabled, and a `default` network that still has its `default-allow-ssh` firewall rule. New projects have both unless an organization policy removes them.

## Cost

Under $0.15 for all three clouds if you clean up the same day. The build runs a `t3.micro` on AWS for three to eight minutes, a `Standard_B2s` with a public IP on Azure for about fifteen, and an `e2-small` on Google Cloud for about five. All three bill by the hour or the second and Packer deletes them when it finishes.

The images are what keeps billing. All three clouds charge about $0.05 per GB-month for image storage: up to $0.40 a month for the AMI's snapshot, up to $1.50 for the Azure gallery version and up to $0.50 for the Compute Engine image. One forgotten run of this lab costs as much as three forgotten runs of the earlier ones, so do every Cleanup section that matches a cloud you built on.

## Steps

### 1. Lay out the project

PKR-101 kept everything in `web.pkr.hcl`. With three sources that file would run past 150 lines, and a change to the Azure settings would show up in the same diff as a change to the install steps. Split it by concern instead:

```bash
mkdir -p multi-cloud-image/scripts
cd multi-cloud-image
```

```text
multi-cloud-image/
├── plugins.pkr.hcl          # packer block: version pins
├── variables.pkr.hcl        # variables and locals
├── sources-aws.pkr.hcl      # one source block per file
├── sources-azure.pkr.hcl
├── sources-gcp.pkr.hcl
├── build.pkr.hcl            # the build block
├── example.pkrvars.hcl      # sample variable values, safe to commit
└── scripts/
    ├── install-nginx.sh
    └── smoke-test.sh
```

When you pass a directory to a Packer command (`packer build .`), Packer reads every file in it whose name ends in `.pkr.hcl` or `.pkr.json` and treats them as one configuration. The file names mean nothing to Packer and neither does the order. A variable declared in `variables.pkr.hcl` is visible in `sources-gcp.pkr.hcl` with no import. Packer doesn't look in subdirectories, which is why the scripts can sit in `scripts/` without being parsed.

The one thing to watch is that passing a single file (`packer build build.pkr.hcl`) loads only that file. In a multi-file project, always pass the directory.

### 2. Pin the plugins and declare the variables

Create `plugins.pkr.hcl`:

```hcl
packer {
  required_version = ">= 1.11"

  required_plugins {
    amazon = {
      source  = "github.com/hashicorp/amazon"
      version = "~> 1.8"
    }
    azure = {
      source  = "github.com/hashicorp/azure"
      version = "~> 2.6"
    }
    googlecompute = {
      source  = "github.com/hashicorp/googlecompute"
      version = "~> 1.2"
    }
  }
}
```

Each cloud's builder ships in its own plugin with its own release schedule, so there are three entries and three independent version constraints. `packer init` installs all of them even if you only ever build on one cloud, because `validate` needs every plugin to check the source blocks.

Create `variables.pkr.hcl`:

```hcl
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
```

The variables carry a cloud prefix because they now share one namespace. PKR-102 and PKR-103 could each call a variable `location` or `zone`; here a bare `region` would leave the reader guessing which cloud it belongs to.

Five variables have no default: the Azure subscription and the three gallery names, and the Google Cloud project. Those identify your accounts, and step 5 covers where their values go.

The locals hold everything the three sources share. `local.now` is read once, so the AMI name, the Compute Engine image name and the gallery version all come from the same instant and you can match them up later. PKR-102 took its gallery version from a variable you bumped by hand. That doesn't work when one command builds three images, so `azure_image_version` derives a version from the clock: year, then month and day, then time of day. `parseint` strips the leading zeros that `formatdate` produces, because the gallery wants plain integers.

The tags are defined once and reused, with a second lowercase copy for Google Cloud, where label keys and values can't contain capitals.

### 3. Write the three sources

Each source is a cut-down version of the one you wrote in its own lab. The names, tags and connection settings are the only things that changed.

`sources-aws.pkr.hcl` is PKR-101's source with the tags moved into locals. It keeps the Session Manager connection, so no inbound port is open:

```hcl
source "amazon-ebs" "web" {
  region        = var.aws_region
  instance_type = "t3.micro"
  ami_name      = "pkr-104-nginx-${local.timestamp}"

  source_ami_filter {
    filters = {
      name                = "al2023-ami-2023.*-x86_64"
      architecture        = "x86_64"
      root-device-type    = "ebs"
      virtualization-type = "hvm"
    }
    owners      = ["amazon"]
    most_recent = true
  }

  # Connect through SSM Session Manager, as in PKR-101. No inbound port.
  ssh_username  = "ec2-user"
  ssh_interface = "session_manager"

  temporary_iam_instance_profile_policy_document {
    Version = "2012-10-17"
    Statement {
      Effect = "Allow"
      Action = [
        "ssm:UpdateInstanceInformation",
        "ssmmessages:CreateControlChannel",
        "ssmmessages:CreateDataChannel",
        "ssmmessages:OpenControlChannel",
        "ssmmessages:OpenDataChannel",
      ]
      Resource = ["*"]
    }
  }

  associate_public_ip_address = true

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }
  imds_support = "v2.0"

  tags          = merge(local.tags, { BaseAMI = "{{ .SourceAMI }}" })
  snapshot_tags = local.tags
  run_tags      = merge(local.tags, { Name = "pkr-104-packer-build" })
}
```

`sources-azure.pkr.hcl` publishes a new version into the gallery PKR-102 created:

```hcl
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
```

`sources-gcp.pkr.hcl` publishes into a new image family:

```hcl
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
```

All three blocks have the same name, `web`, and that's allowed. A source is identified by its type and name together, so these are `amazon-ebs.web`, `azure-arm.web` and `googlecompute.web`. You'll type those three strings a lot in the rest of the lab.

Be clear about what the Azure and Google Cloud sources leave open. The AWS build instance accepts no inbound connections. The other two use their builders' default connection, which is SSH to a public address: on Azure the temporary network security group allows port 22 from anywhere, and on Google Cloud the `default` network's `default-allow-ssh` rule does the same. Each build VM lives for a few minutes and accepts only the temporary key Packer generated, which is acceptable for a lab. For anything you'd keep, copy `allowed_inbound_ip_addresses` from PKR-102 and the IAP tunnel settings and private network from PKR-103 into these files. They're left out here so the page stays about the multi-source material.

The three images also aren't the same operating system: Amazon Linux 2023, Ubuntu 24.04 and Debian 12. That's the normal state of a multi-cloud image, and it's the reason the next step needs a script that can cope with two package managers.

### 4. Share the provisioning between sources

The three earlier labs each had an `inline` list with the install commands. Copying those lists into one build block would mean three provisioners that do the same job, each restricted to one source, and three places to edit when the page content changes. Put the logic in a script file instead. A file can branch, it can be linted with `shellcheck` and run by hand on a test VM, and a diff of it shows up as a change to a shell script and not to a list of quoted strings.

Create `scripts/install-nginx.sh`:

```bash
#!/usr/bin/env bash
# Installs nginx and writes the lab page. Runs on Amazon Linux 2023 (dnf)
# and on Ubuntu or Debian (apt).
set -euo pipefail

build_source="${BUILD_SOURCE:-unknown}"

# Ubuntu images finish their first-boot setup with cloud-init, which holds
# the apt lock while it runs. Wait for it where it exists.
if command -v cloud-init >/dev/null 2>&1; then
  sudo cloud-init status --wait >/dev/null || true
fi

if command -v dnf >/dev/null 2>&1; then
  sudo dnf install -y nginx
  docroot=/usr/share/nginx/html
elif command -v apt-get >/dev/null 2>&1; then
  export DEBIAN_FRONTEND=noninteractive
  sudo apt-get -o DPkg::Lock::Timeout=120 update
  sudo -E apt-get -o DPkg::Lock::Timeout=120 install -y nginx curl
  docroot=/var/www/html
else
  echo "install-nginx.sh: no dnf or apt-get on this image" >&2
  exit 1
fi

sudo systemctl enable nginx
echo "<h1>Baked by Packer on ${build_source}</h1>" | sudo tee "${docroot}/index.html"
```

The script asks the machine which package manager it has and never asks which cloud it's on. That keeps it correct if you later switch the AWS source to Ubuntu. The package manager decides the document root too, since the Amazon Linux package serves `/usr/share/nginx/html` and the Debian and Ubuntu packages serve `/var/www/html`. An image with neither tool fails the build with a message that names the script.

Create `scripts/smoke-test.sh`:

```bash
#!/usr/bin/env bash
# Fails the build unless nginx serves the lab page.
set -euo pipefail

sudo systemctl start nginx
curl --fail --silent --retry 5 --retry-connrefused http://localhost/ | grep 'Baked by Packer'
```

`set -o pipefail` matters here. Without it the exit status of the pipeline is `grep`'s alone, and a `curl` failure could be masked.

Now create `build.pkr.hcl`:

```hcl
build {
  sources = [
    "source.amazon-ebs.web",
    "source.azure-arm.web",
    "source.googlecompute.web",
  ]

  provisioner "shell" {
    environment_vars = ["BUILD_SOURCE=${source.type}"]
    script           = "scripts/install-nginx.sh"
  }

  # Smoke test. A source whose image can't serve the page produces no image.
  provisioner "shell" {
    script = "scripts/smoke-test.sh"
  }

  # Azure only: remove the build user and machine identity so the image is
  # generalized. This has to be the last provisioner.
  provisioner "shell" {
    only            = ["azure-arm.web"]
    execute_command = "chmod +x {{ .Path }}; {{ .Vars }} sudo -E sh '{{ .Path }}'"
    inline_shebang  = "/bin/sh -x"
    inline = [
      "/usr/sbin/waagent -force -deprovision+user && export HISTSIZE=0 && sync",
    ]
  }

  post-processor "manifest" {
    output     = "packer-manifest.json"
    strip_path = true
    custom_data = {
      cloud = source.type
    }
  }
}
```

A `build` block with three sources is three builds. Packer runs the provisioners, top to bottom, once for each source, on that source's own VM. The builds don't share anything at run time, and one failing doesn't stop the others.

Inside a build block, `source.type` and `source.name` describe the source currently being built. Here `source.type` is `amazon-ebs`, `azure-arm` or `googlecompute`, and `source.name` is `web` for all three. The first provisioner passes the type to the script as `BUILD_SOURCE`, so each image's page says which builder made it.

The third provisioner is the per-source difference. Azure images have to be deprovisioned with `waagent` before capture, as PKR-102 explained, and `waagent` doesn't exist on the other two. `only` takes a list of sources in `type.name` form, without the `source.` prefix used in the `sources` list, and the provisioner runs for those sources and is skipped for the rest. `except` is the inverse: `except = ["azure-arm.web"]` would run a provisioner on AWS and Google Cloud and skip Azure. Post-processors accept both keywords too.

Packer has a second mechanism, `override`, which keeps one provisioner but swaps some of its settings for a named source. It doesn't fit this project, and the reason is a trap: `override` is keyed by source name alone, so `override = { web = { ... } }` would apply to all three sources here. If you want to use it, give the sources different names. `only` and `except` take the full `type.name` and don't have the problem.

The `manifest` post-processor comes up in step 7.

### 5. Supply your account values

The Azure subscription and the Google Cloud project differ for every person who runs this, and they don't belong in a public repo. Variable files solve both problems. A variable file has the same syntax as a template but contains only assignments.

Create `example.pkrvars.hcl`. This one holds placeholders and is safe to commit:

```hcl
# Copy to lab.auto.pkrvars.hcl and fill in your own values.
# Leave the placeholders for any cloud you aren't building on.

# az account show --query id --output tsv
azure_subscription_id  = "00000000-0000-0000-0000-000000000000"
azure_resource_group   = "rg-pkr-102"
azure_gallery_name     = "gal_pkr_102"
azure_image_definition = "nginx-ubuntu-2404"

# gcloud config get-value project
gcp_project_id = "your-project-id"
```

Copy it to a file of your own and keep that file out of git:

```bash
cp example.pkrvars.hcl lab.auto.pkrvars.hcl
printf '%s\n' '*.auto.pkrvars.hcl' 'packer-manifest.json' > .gitignore
```

Edit `lab.auto.pkrvars.hcl` and replace the subscription ID and project ID with yours. The two comments show the commands that print them. The gallery names already match PKR-102. If you're skipping a cloud, leave its placeholders alone. Every variable needs a value before Packer will do anything, even the ones used only by a source you never build.

The file name decides how Packer finds it. Any file in the directory ending in `.auto.pkrvars.hcl` is loaded automatically, in alphabetical order. A file ending in plain `.pkrvars.hcl`, like the example, is ignored unless you name it with `-var-file=example.pkrvars.hcl`. Values from `-var-file` and `-var` on the command line win over the automatic files.

The two styles suit different situations. An automatic file is convenient for values that are always the same on your machine, which is the case here. An explicit `-var-file` is better when you choose between several sets of values, for example `-var-file=dev.pkrvars.hcl` against `-var-file=prod.pkrvars.hcl`, because the choice is visible in the command and nothing is picked up by accident.

These values are identifiers, not credentials. Packer still signs in through the AWS CLI's role, `az login` and Application Default Credentials. Don't put a secret in a variable file.

### 6. Install, validate and choose what to build

```bash
packer init .
packer fmt -recursive .
packer validate .
```

`init` should report three installed plugins, one each from `github.com/hashicorp/amazon`, `azure` and `googlecompute`. It prints nothing if they're already installed. `validate` should print `The configuration is valid.` It checks all three sources without calling any cloud, so it passes with placeholder values and with no credentials at all. You can run it against the committed sample to prove the template is sound before you've created your own file:

```bash
packer validate -var-file=example.pkrvars.hcl .
```

Now decide which clouds to build on. `-only` takes a comma-separated list of build names, and a build's name is its source in `type.name` form:

```bash
# One cloud
packer build -only='amazon-ebs.web' .

# Two clouds
packer build -only='amazon-ebs.web,googlecompute.web' .

# Everything except one
packer build -except='azure-arm.web' .

# All three
packer build .
```

Run the one that matches your accounts. The names accept globs, so `-only='amazon-ebs.*'` selects every `amazon-ebs` source in the project. Quote the value so your shell doesn't expand the `*`.

Two details catch people. If nothing matches, Packer doesn't build anything and says that no build was selected, so a typo in the name is obvious straight away. And if you give the build block a name, as in `build { name = "nginx" ... }`, the build names become `nginx.amazon-ebs.web` and so on, and `-only='amazon-ebs.web'` stops matching. The `only` and `except` keywords inside a provisioner are different: they always match the bare `type.name`, whether or not the build block has a name.

Builds run in parallel by default. With all three selected, Packer starts three VMs at once and the output of the three interleaves, each line prefixed with the build it came from (`==> azure-arm.web:`). The whole run takes as long as the slowest build, which is Azure at around fifteen minutes because of the gallery replication at the end. To read the log of one build at a time, run them in sequence:

```bash
packer build -parallel-builds=1 .
```

The default is `0`, meaning no limit. A CI runner with limited memory or a cloud quota on concurrent instances are the usual reasons to set a number.

The last lines list an artifact for each build that succeeded: an AMI ID with its region for `amazon-ebs.web`, the gallery image version for `azure-arm.web`, and an image name with its project for `googlecompute.web`. Because the manifest post-processor passes each artifact through, you may see every line twice. If one build fails, the other two still finish and keep their images, and Packer exits non-zero and names the failed build above the artifact list.

If the AWS build stalls at "Waiting for SSH", see the note in PKR-101. If the Google Cloud build times out waiting for SSH, your `default` network has no rule that allows port 22. If the Azure build fails while publishing with an error about the image definition, the gallery from PKR-102 is missing or was created without Trusted Launch.

### 7. Read the manifest

The build wrote `packer-manifest.json` next to your templates. Each build appended one entry when it finished:

```bash
jq . packer-manifest.json
```

The file has a `builds` array and a `last_run_uuid`. Each entry in `builds` has `name` (the source name, `web`), `builder_type`, `build_time` as a Unix timestamp, `files` (which is `null` for cloud builders), `artifact_id`, the `packer_run_uuid` of the run that made it, and your `custom_data`. The artifact ID's format belongs to each builder:

| `builder_type` | `artifact_id` looks like |
| --- | --- |
| `amazon-ebs` | `us-east-1:ami-0123456789abcdef0` |
| `azure-arm` | the resource ID of the gallery image version, starting `/subscriptions/` |
| `googlecompute` | the image name, `pkr-104-nginx-20261219-093000` |

The manifest is never reset. Every run adds its builds to the same file, so after two runs it holds up to six entries. `last_run_uuid` is how you pick out the newest ones:

```bash
jq -r '.last_run_uuid as $run
  | .builds[]
  | select(.packer_run_uuid == $run)
  | [.builder_type, .artifact_id]
  | @tsv' packer-manifest.json
```

You should see one line for each cloud you built on in the most recent run, with the builder type in the first column and that cloud's artifact ID in the second.

A pipeline usually wants one value. This prints just the AMI ID from the last run, with the region prefix removed:

```bash
jq -r '.last_run_uuid as $run
  | .builds[]
  | select(.packer_run_uuid == $run and .builder_type == "amazon-ebs")
  | .artifact_id
  | split(":")[1]' packer-manifest.json
```

That's the handoff between an image build and whatever deploys it: the build job writes the manifest, and the deploy job reads the ID from it and passes it to Terraform as a variable. `strip_path = true` only affects builders that produce local files, and it's set here so the file never records a path from your machine.

## Verify

Start with the manifest, which covers every cloud in one command:

```bash
jq -r '.last_run_uuid as $run
  | [.builds[] | select(.packer_run_uuid == $run) | .custom_data.cloud]
  | sort | join(" ")' packer-manifest.json
```

After a full build you should see `amazon-ebs azure-arm googlecompute`. After a partial build you should see the sources you selected.

Then check each cloud you built on.

### AWS

```bash
aws ec2 describe-images \
  --region us-east-1 \
  --owners self \
  --filters "Name=tag:Lab,Values=pkr-104" \
  --query 'Images[].{id:ImageId,name:Name,state:State,imds:ImdsSupport}' \
  --output table
```

You should see one image for each build, with state `available`, a name starting `pkr-104-nginx-` and `v2.0` for IMDS support. With a single image the AWS CLI prints the table vertically, one line per field, instead of a row under column headers. The ID matches the one in the manifest.

### Azure

```bash
az sig image-version list \
  --resource-group rg-pkr-102 \
  --gallery-name gal_pkr_102 \
  --gallery-image-definition nginx-ubuntu-2404 \
  --query '[].{version:name,state:provisioningState,location:location}' \
  --output table
```

You should see a version whose number starts with the current year, such as `2026.1219.93000`, with state `Succeeded`. If the `1.0.0` version from PKR-102 is still there, it's listed too.

### Google Cloud

```bash
gcloud compute images list \
  --project "$(gcloud config get-value project)" \
  --filter="labels.lab=pkr-104" \
  --format="table(name,family,status,labels.environment)"
```

You should see one image with a name starting `pkr-104-nginx-`, the family `pkr-104-nginx`, status `READY` and the label value `dev`.

The three image names share a timestamp, because all of them came from `local.now`. That's the quickest way to confirm they belong to the same run.

## Cleanup

Do the section for every cloud you built on. If you ran the build more than once, each section removes all of this lab's images, not only the newest.

### AWS

The same loop as PKR-101, with this lab's tag. It deregisters each AMI and then deletes its snapshot, which is the part that bills:

```bash
for ami in $(aws ec2 describe-images --region us-east-1 --owners self \
    --filters "Name=tag:Lab,Values=pkr-104" \
    --query 'Images[].ImageId' --output text); do
  snapshots=$(aws ec2 describe-images --region us-east-1 --image-ids "$ami" \
    --query 'Images[0].BlockDeviceMappings[].Ebs.SnapshotId' --output text)

  echo "Deregistering $ami"
  aws ec2 deregister-image --region us-east-1 --image-id "$ami"

  echo "$snapshots" | tr '\t' '\n' | while read -r snapshot; do
    [ -n "$snapshot" ] || continue
    echo "Deleting $snapshot"
    aws ec2 delete-snapshot --region us-east-1 --snapshot-id "$snapshot"
  done
done
```

Check both are gone:

```bash
aws ec2 describe-images --region us-east-1 --owners self \
  --filters "Name=tag:Lab,Values=pkr-104" --query 'Images[].ImageId'

aws ec2 describe-snapshots --region us-east-1 --owner-ids self \
  --filters "Name=tag:Lab,Values=pkr-104" --query 'Snapshots[].SnapshotId'
```

Both should print an empty list.

### Azure

This lab's versions all start with the year, which separates them from PKR-102's `1.0.0`. Delete each one:

```bash
for version in $(az sig image-version list \
    --resource-group rg-pkr-102 \
    --gallery-name gal_pkr_102 \
    --gallery-image-definition nginx-ubuntu-2404 \
    --query "[?starts_with(name, '20')].name" --output tsv); do
  echo "Deleting version $version"
  az sig image-version delete \
    --resource-group rg-pkr-102 \
    --gallery-name gal_pkr_102 \
    --gallery-image-definition nginx-ubuntu-2404 \
    --gallery-image-version "$version"
done
```

Run the `az sig image-version list` command from the Verify section again. No version starting with the year should remain.

The gallery, the image definition and the resource group belong to PKR-102 and cost nothing while empty. If you're finished with both labs, remove them with the Cleanup section of [PKR-102](./pkr-102-azure-image.md).

### Google Cloud

```bash
for image in $(gcloud compute images list \
    --filter="labels.lab=pkr-104" --format="value(name)"); do
  gcloud compute images delete "$image" --quiet
done

gcloud compute images list --filter="labels.lab=pkr-104" --format="value(name)"
```

The last command should print nothing. An image family isn't a resource of its own, so once its last image is deleted, `pkr-104-nginx` no longer exists.

### Interrupted builds

If you stopped a build with Ctrl+C or it crashed, look for what Packer didn't get to delete:

- On AWS, an instance tagged `Lab=pkr-104` and an IAM role whose name starts with `packer-`.
- On Azure, a resource group whose name starts with `pkr-Resource-Group-`. Deleting the group removes the VM, disk, network and public IP inside it.
- On Google Cloud, an instance labeled `lab=pkr-104` and a disk whose name starts with `packer-`.

Finally, delete `packer-manifest.json` if you don't want the next run appended to this one's entries.

## Going further

- Rename the sources to `aws`, `azure` and `gcp`, then replace the `only` provisioner with an `override` on a single provisioner. Work out what your `-only` flags have to become.
- Give the build block a `name` and run `packer build -only='*.googlecompute.*' .` to see how the build names change in the output and the manifest.
- Move the Azure and Google Cloud sources to the tightened connections from PKR-102 and PKR-103, so that no build VM in this project accepts SSH from the internet.
- Add a `shell-local` post-processor with `only = ["amazon-ebs.web"]` that prints the new AMI ID, and confirm it runs once in a three-cloud build.
- Add `-var-file` support for two environments: write `dev.pkrvars.hcl` and `prod.pkrvars.hcl` that set different regions, and add an `environment` variable that feeds the tags.
- Run `shellcheck scripts/*.sh` and `packer validate -var-file=example.pkrvars.hcl .` in a CI job on every pull request. Neither needs cloud credentials.
- Make the three images the same operating system by switching the AWS source to Ubuntu 24.04 (owner `099720109477` is Canonical). Which branch of `install-nginx.sh` becomes dead code, and would you delete it?
