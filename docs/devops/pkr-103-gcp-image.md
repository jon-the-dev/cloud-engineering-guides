# PKR-103: Bake a Google Cloud image with Packer

You build a Compute Engine image with nginx already installed and publish it into an image family, so anything that launches from the family gets your newest build. It's the same job as [PKR-101](./Packer.md) on a different cloud: Packer starts a temporary instance, runs your install steps, turns the disk into an image and deletes the instance.

The build instance in this lab has no external IP address. Packer reaches it through an Identity-Aware Proxy (IAP) tunnel and the instance reaches the package mirrors through Cloud NAT. [Immutable infrastructure](./Immutable.md) covers why you bake images at all.

## Objectives

- Build a Compute Engine image with the `googlecompute` builder, signed in with your own Google account instead of a service account key
- Pick the base image by family and publish your image into a family of its own
- Provision an instance that has no external IP, through an IAP tunnel
- Roll a family back by deprecating its newest image
- Delete the images and the network the lab created

## Prerequisites

- [PKR-101: Bake an AMI with Packer](./Packer.md). This lab assumes you know what the `packer` block, `init`, `fmt` and `validate` do.
- [Packer](https://developer.hashicorp.com/packer/install) 1.11 or newer (`packer version`)
- The [gcloud CLI](https://cloud.google.com/sdk/docs/install) (`gcloud version`). Packer shells out to it to open the IAP tunnel.
- A Google Cloud project with billing enabled. The site's [prerequisites](../getting-started/prerequisites.md) page only covers AWS, so use a sandbox project you can throw away.
- Code: [`labs/packer/pkr-103-gcp-image`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/packer/pkr-103-gcp-image)

Sign in twice. The two commands store separate credentials: the first is for `gcloud` itself, which runs the tunnel, and the second writes Application Default Credentials, which is what the Packer plugin uses to call the Compute Engine API.

```bash
gcloud auth login
gcloud auth application-default login
```

Neither one creates a service account key file, and the template never names one.

The Owner role on a sandbox project covers everything here. In a shared project you need Compute Instance Admin (v1) (`roles/compute.instanceAdmin.v1`) to run the build, IAP-secured Tunnel User (`roles/iap.tunnelResourceAccessor`) to open the tunnel, and Compute Network Admin plus Compute Security Admin to create the network and firewall rule in step 2.

## Cost

Under $0.10 if you clean up the same day. The build runs an `e2-small` (about $0.017 an hour in us-central1) for roughly five minutes, twice. Cloud NAT bills $0.005 an hour for its IP address, $0.0014 an hour for each instance using it, and $0.045 per GiB it processes, which for an `apt-get install` of nginx is a fraction of a cent. IAP TCP forwarding has no charge.

Two things keep billing if you forget them. Each image costs $0.05 per GiB a month for the data it stores, so at most $0.50 a month for the 10 GB Debian disk. The NAT gateway's IP address costs about $3.65 a month whether or not anything is using it, which makes it the part of the Cleanup section you can't skip.

## Steps

### 1. Choose the project and enable the APIs

Put your project ID in a variable and make it the default for `gcloud`. Every command below relies on both.

```bash
export PROJECT_ID="your-project-id"
gcloud config set project "$PROJECT_ID"
gcloud services enable compute.googleapis.com iap.googleapis.com
```

Enabling the Compute Engine API on a new project can take a minute. The IAP API has to be on before Packer can open a tunnel, and nothing enables it for you.

### 2. Build a network with no way in from the internet

PKR-101 gave its build instance a public IP and a security group with no inbound rules. On Google Cloud you can go one step further and give the instance no external IP at all, but then you have to supply the two paths it loses: a way for Packer to reach port 22, and a way for the instance to download packages.

```bash
gcloud compute networks create pkr-103 --subnet-mode=auto

gcloud compute firewall-rules create pkr-103-allow-iap-ssh \
  --network=pkr-103 \
  --direction=INGRESS \
  --allow=tcp:22 \
  --source-ranges=35.235.240.0/20 \
  --target-tags=pkr-103-build

gcloud compute routers create pkr-103-router \
  --network=pkr-103 \
  --region=us-central1

gcloud compute routers nats create pkr-103-nat \
  --router=pkr-103-router \
  --region=us-central1 \
  --auto-allocate-nat-external-ips \
  --nat-all-subnet-ip-ranges
```

The network is a new one because a project's `default` network ships with a rule that allows SSH from `0.0.0.0/0`. A network you create starts with no ingress rules, so the one rule you add is the whole inbound policy.

That rule allows TCP 22 from `35.235.240.0/20` only, and only to instances carrying the network tag `pkr-103-build`. The range is the block Google uses for IAP TCP forwarding. When you open an IAP tunnel, Google checks your identity and your IAM permission first and then connects to the instance's internal address from that range. Nobody on the internet can reach port 22, with or without a key.

The router and NAT gateway handle the other direction. An instance with no external IP has no route to the internet, and `apt-get` needs one: Debian's packages come from `deb.debian.org`, which isn't a Google API, so Private Google Access wouldn't help. Cloud NAT gives every instance in the region outbound connections through an address Google allocates, and accepts nothing inbound.

### 3. Write the template

Make a directory and create `web.pkr.hcl` in it:

```bash
mkdir golden-image
cd golden-image
```

```hcl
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
```

The shape is the one you wrote in PKR-101. These are the parts that changed.

`project_id` has no default, so Packer refuses to run until you pass one. There's no credentials setting anywhere in the file. With none given, the plugin falls back to Application Default Credentials, which is the file `gcloud auth application-default login` wrote.

`source_image_family` replaces PKR-101's `source_ami_filter`. Google publishes Debian images in the `debian-cloud` project, and the family `debian-12` always resolves to the newest Debian 12 image that hasn't been deprecated. Naming the project does the job `owners = ["amazon"]` did: Packer only looks for the family in a project you trust.

`image_family` puts your own image into a family the same way. Each build gets a unique `image_name` with a timestamp in it, and all of them share the family `pkr-103-nginx`. Step 6 shows what that buys you.

The five network lines go together. `network` and `tags` place the instance in the network from step 2 and attach the tag the firewall rule targets. `omit_external_ip` creates the instance without an external address, and the plugin requires `use_internal_ip` alongside it. `use_iap` has Packer run `gcloud compute start-iap-tunnel` on your machine and point its SSH client at the local end of the tunnel. `ssh_username` can be any name: the guest agent on the Debian image creates that user with sudo rights and installs the temporary key Packer generated.

`disable_default_service_account` launches the build instance with no service account attached. Left alone, a Compute Engine instance runs as the project's default service account, which in many projects holds the Editor role. Installing nginx doesn't call any Google API, so the instance gets no identity at all.

Labels on Google Cloud are stricter than AWS tags. Keys and values allow only lowercase letters, digits, `-` and `_`, which is why these read `project` and `lab` where PKR-101 had `Project` and `Lab`. `image_labels` go on the image and `labels` go on the temporary instance, so you can find either one later with the same filter.

The provisioners differ only where Debian does. The package manager is `apt-get`, and the web root is `/var/www/html`. `DPkg::Lock::Timeout=120` makes apt wait up to two minutes for the package lock, because a freshly booted Debian instance sometimes runs its own apt job in the first minute and a build that loses that race fails for no good reason. The smoke test is the same idea as before: a provisioner that exits non-zero fails the build, Packer deletes the instance, and no image is created.

### 4. Install the plugin and validate

```bash
packer init .
packer fmt .
packer validate -var "project_id=$PROJECT_ID" .
```

`init` should report that it installed a `github.com/hashicorp/googlecompute` plugin at version 1.2 or later. `validate` needs the variable because `project_id` has no default, and should print `The configuration is valid.` It doesn't call Google Cloud, so it passes even if your credentials or the network are wrong. The build is where you find that out.

### 5. Build

```bash
packer build -var "project_id=$PROJECT_ID" .
```

The build takes about five minutes. In order, expect to see Packer look up the source image, create the instance, wait for it to become ready, print `Step Launch IAP Tunnel...` and pause for about 30 seconds while the tunnel comes up, connect over SSH, run the two provisioners (the `apt-get` output scrolls past, then the smoke test prints the page's HTML), delete the instance, create the image from its disk, and delete the disk.

The last lines name the artifact:

```text
==> Builds finished. The artifacts of successful builds are:
--> googlecompute.web: A disk image was created in the 'your-project-id' project: pkr-103-nginx-20260101-120000
```

Your project ID and timestamp will be different.

If the tunnel step fails with an authorization error, your account is missing the IAP-secured Tunnel User role or the IAP API isn't enabled. If the tunnel opens but Packer times out waiting for SSH, check the firewall rule's source range and target tag. If the project enforces OS Login, keys in instance metadata are ignored, and you need to add `use_os_login = true` to the source block. If `apt-get update` hangs, the NAT gateway from step 2 is missing or in a different region from the zone you're building in.

### 6. Build again, then roll back

Run the same build a second time:

```bash
packer build -var "project_id=$PROJECT_ID" .
```

You now have two images in one family. Ask the family which one it points to:

```bash
gcloud compute images describe-from-family pkr-103-nginx --format="value(name)"
```

You should see the name of the image from the second build. Anything that launches from the family, such as an instance template with `--image-family=pkr-103-nginx`, gets that image without you editing an image name anywhere.

Now pretend the second build was bad. Deprecate it:

```bash
NEWEST=$(gcloud compute images describe-from-family pkr-103-nginx --format="value(name)")
gcloud compute images deprecate "$NEWEST" --state=DEPRECATED
gcloud compute images describe-from-family pkr-103-nginx --format="value(name)"
```

The family now returns the image from the first build. A family resolves to its newest image that isn't deprecated, so marking one image is the whole rollback. Nothing was deleted, running instances aren't touched, and the next launch from the family gets the older image.

Setting the state back to `ACTIVE` undoes it:

```bash
gcloud compute images deprecate "$NEWEST" --state=ACTIVE
```

## Verify

Describe whatever the family points to:

```bash
gcloud compute images describe-from-family pkr-103-nginx \
  --format="yaml(name,family,status,diskSizeGb,labels)"
```

You should see a name starting `pkr-103-nginx-` (the second build's, if you reactivated it), `family: pkr-103-nginx`, `status: READY`, and the three labels from the template.

List every image the lab built. `--show-deprecated` matters here, because `images list` hides deprecated images by default:

```bash
gcloud compute images list \
  --no-standard-images \
  --show-deprecated \
  --filter="labels.lab=pkr-103" \
  --format="table(name,family,status,deprecated.state)"
```

You should see one row for each build you ran.

Confirm no build instance is still around:

```bash
gcloud compute instances list --filter="labels.lab=pkr-103" --format="value(name,zone)"
```

The command should print nothing.

## Cleanup

A Compute Engine image is a single resource, so there's no separate snapshot to chase the way there was with an AMI. Delete every image this lab built, deprecated ones included:

```bash
for image in $(gcloud compute images list --no-standard-images --show-deprecated \
    --filter="labels.lab=pkr-103" --format="value(name)"); do
  echo "Deleting $image"
  gcloud compute images delete "$image" --quiet
done
```

Then remove the network from step 2. Order matters, because the network can't be deleted while anything still uses it:

```bash
gcloud compute routers nats delete pkr-103-nat \
  --router=pkr-103-router --region=us-central1 --quiet
gcloud compute routers delete pkr-103-router --region=us-central1 --quiet
gcloud compute firewall-rules delete pkr-103-allow-iap-ssh --quiet
gcloud compute networks delete pkr-103 --quiet
```

Check that nothing is left:

```bash
gcloud compute images list --no-standard-images --show-deprecated \
  --filter="labels.lab=pkr-103" --format="value(name)"

gcloud compute instances list --filter="labels.lab=pkr-103" --format="value(name,zone)"

gcloud compute firewall-rules list --filter="name~^pkr-103" --format="value(name)"

gcloud compute routers list --filter="name~^pkr-103" --format="value(name)"

gcloud compute networks list --filter="name=pkr-103" --format="value(name)"
```

All five should print nothing.

Packer itself creates no firewall rule on Google Cloud, so the one you made is the only one to remove. If a build was interrupted, the instance may still exist, and deleting the network fails with a message saying it's in use. Find the instance with the `instances list` command above, delete it with `gcloud compute instances delete NAME --zone=us-central1-a`, check `gcloud compute disks list --filter="name~^packer-"` for a leftover boot disk, and run the network commands again.

## Going further

- Launch an instance from the family with `gcloud compute instances create --image-family=pkr-103-nginx --image-project="$PROJECT_ID"`, add a firewall rule that allows port 80 from your address, and curl it. Delete both afterward.
- Break the smoke test on purpose (grep for text the page doesn't contain), run the build, and confirm the family still points to the previous image.
- Set `deprecate_at` in the template so each image deprecates itself on a date, and write down a retention rule: how many past images do you keep, and what deletes the rest?
- Add a `manifest` post-processor so the build writes the image name to a JSON file a pipeline can read. The builder exposes the resolved base image as `build.SourceImageName`, which is worth recording next to it.
- Turn on Shielded VM features for the image with `enable_secure_boot`, `enable_vtpm` and `enable_integrity_monitoring`.
- Run the build from a pipeline with no key file by using Workload Identity Federation and the plugin's `impersonate_service_account` setting. The service account needs the same roles your user did, including IAP-secured Tunnel User.
- Build an ARM image: use the family `debian-12-arm64` and a `t2a` or `c4a` machine type in a zone that offers one.
