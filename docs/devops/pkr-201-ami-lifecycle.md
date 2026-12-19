# PKR-201: AMI lifecycle on AWS

PKR-101 got one AMI built. Once a pipeline builds an AMI on every change, three new problems show up: nothing knows which AMI is the current one, old images stay launchable forever, and every build leaves a snapshot that bills until someone deletes it. In this lab you extend the PKR-101 template so the AMI is encrypted, copied to a second region and flagged for deprecation, then you publish its ID where other tools can find it and write the script that retires old builds.

## Objectives

- Encrypt an AMI's snapshot, and explain when the default key isn't enough
- Copy an AMI to a second region as part of the build
- Set a deprecation date at build time
- Write the AMI IDs to a manifest and publish them to SSM Parameter Store
- Resolve the current AMI from a launch template or Terraform without hard-coding an ID
- Keep the newest N AMIs and delete the rest, snapshots included

## Prerequisites

- [PKR-101: Bake an AMI with Packer](./Packer.md), including its tools: Packer 1.11 or newer, the Session Manager plugin, and a default VPC in us-east-1
- [`jq`](https://jqlang.org/) (`jq --version`)
- Code: [`labs/packer/pkr-201-ami-lifecycle`](https://github.com/jon-the-dev/cloud-engineering-guides/tree/main/labs/packer/pkr-201-ami-lifecycle)

On top of what PKR-101 needed, your role must be able to copy images between regions, set image deprecation, and write and delete SSM parameters. An administrator role in a sandbox account covers it.

## Cost

Under $0.10 if you clean up the same day. You run two builds, each a `t3.micro` for six to seven minutes, plus a small inter-region data transfer charge for each copy to us-west-2.

The part that keeps billing is snapshots. Standard EBS snapshot storage is $0.05 per GB-month in both us-east-1 and us-west-2, and the copy in the second region is a separate snapshot with its own bill. One build of this lab's 8 GB image costs up to $0.40 a month per region, so up to $0.80 a month across the two. The lab builds twice, which makes $1.60 a month if you walk away without cleaning up. A pipeline that builds daily and never prunes is carrying 60 snapshots and up to $24 a month after the first month, and that number only goes up.

Nothing else here has a standing charge. Standard-tier SSM parameters are free, and the AWS managed `aws/ebs` key has no monthly fee. The lab doesn't create a customer managed KMS key, because each one costs $1 a month.

## Steps

### 1. Extend the template

Copy your PKR-101 directory, or start a new one, and replace `web.pkr.hcl` with this:

```bash
mkdir ami-lifecycle
cd ami-lifecycle
```

```hcl
packer {
  required_version = ">= 1.11"

  required_plugins {
    amazon = {
      source  = "github.com/hashicorp/amazon"
      version = "~> 1.8"
    }
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "copy_regions" {
  type    = list(string)
  default = ["us-west-2"]
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "share_account_ids" {
  type    = list(string)
  default = []
}

locals {
  timestamp = formatdate("YYYYMMDD-hhmmss", timestamp())

  # 720 hours is 30 days.
  deprecate_at = timeadd(timestamp(), "720h")
}

source "amazon-ebs" "web" {
  region        = var.region
  instance_type = var.instance_type
  ami_name      = "pkr-201-nginx-${local.timestamp}"

  # Encrypt the snapshot with the account's default aws/ebs key.
  encrypt_boot = true

  # Copy the finished AMI to these regions. Each copy gets its own AMI ID.
  ami_regions = var.copy_regions

  # Accounts allowed to launch the AMI. Empty means private.
  ami_users = var.share_account_ids

  # Flag the AMI as deprecated 30 days after the build.
  deprecate_at = local.deprecate_at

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

  # Connect through SSM Session Manager. Packer opens no inbound port.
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

  # The build instance needs a route out to reach SSM and the package repos.
  associate_public_ip_address = true

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required"
  }
  imds_support = "v2.0"

  tags = {
    Name        = "pkr-201-nginx"
    Project     = "cloud-engineering-labs"
    Environment = "dev"
    Lab         = "pkr-201"
    BaseAMI     = "{{ .SourceAMI }}"
  }
  snapshot_tags = {
    Name        = "pkr-201-nginx"
    Project     = "cloud-engineering-labs"
    Environment = "dev"
    Lab         = "pkr-201"
  }
  run_tags = {
    Name        = "pkr-201-packer-build"
    Project     = "cloud-engineering-labs"
    Environment = "dev"
    Lab         = "pkr-201"
  }
}

build {
  sources = ["source.amazon-ebs.web"]

  provisioner "shell" {
    inline = [
      "sudo dnf install -y nginx",
      "sudo systemctl enable nginx",
      "echo '<h1>Baked by Packer</h1>' | sudo tee /usr/share/nginx/html/index.html",
    ]
  }

  # Smoke test. If nginx doesn't serve the page, the build fails and no AMI is made.
  provisioner "shell" {
    inline = [
      "sudo systemctl start nginx",
      "curl --fail --silent http://localhost/ | grep 'Baked by Packer'",
    ]
  }

  # Record the AMI ID for every region in a file the publish script reads.
  post-processor "manifest" {
    output     = "manifest.json"
    strip_path = true
  }
}
```

Everything from `source_ami_filter` down to the smoke test is unchanged from PKR-101 apart from the `pkr-201` names and tags. Five things are new.

`encrypt_boot = true` encrypts the AMI's snapshot. The Amazon Linux base image is unencrypted, and without this setting Packer keeps whatever the source had. With it, Packer builds a temporary unencrypted AMI, makes an encrypted copy, then deregisters the temporary one and deletes its snapshot. No `kms_key_id` is set, so the copy uses the account's default EBS key, the AWS managed key with the alias `aws/ebs`. If your account already has "always encrypt new EBS volumes" turned on, the image is encrypted whether you set this or not.

`ami_regions` copies the finished AMI to each region in the list. The copy in us-west-2 is a different AMI with a different ID, backed by its own snapshot stored in us-west-2. Tags, snapshot tags and the deprecation date are applied in every region. The copy is encrypted with us-west-2's own default `aws/ebs` key, because KMS keys don't cross regions.

`deprecate_at` takes a UTC timestamp in the form `YYYY-MM-DDTHH:MM:SSZ`. The template computes one with `timeadd(timestamp(), "720h")`, 30 days after the build starts. Deprecation is a flag. After that time the AMI still exists and anything that names its ID can still launch it, but it stops appearing in `describe-images` results for accounts other than the owner, and the console marks it as deprecated. It tells people to stop picking the image. It deletes nothing, which is what step 6 is for.

`ami_users` lists the account IDs allowed to launch the AMI. The default here is an empty list, so the AMI stays private. Step 2 shows why you can't just fill it in.

The `manifest` post-processor writes a JSON file after a successful build. Until now the only record of the AMI ID was the last lines of Packer's terminal output. Add the file to `.gitignore`, because it changes on every build:

```bash
echo "manifest.json" > .gitignore
```

### 2. Validate, and see what sharing requires

```bash
packer init .
packer fmt .
packer validate .
```

`init` prints nothing if the Amazon plugin is already installed from PKR-101. `validate` should print `The configuration is valid.`

Now ask for the AMI to be shared with another account. The account ID here is a placeholder and nothing is built:

```bash
packer validate -var 'share_account_ids=["111122223333"]' .
```

Validation fails with `Cannot share AMI encrypted with default KMS key`. The other account would need to decrypt the snapshot to launch from it, and an AWS managed key like `aws/ebs` can't be used from outside the account that owns it. You have two ways out. Leave the image unencrypted, which most security baselines rule out. Or encrypt with a customer managed key (CMK) whose key policy lets the other account use it.

The CMK version of the template adds a key for the build region and one for each copy region:

```hcl
  encrypt_boot = true
  kms_key_id   = "alias/golden-ami"
  region_kms_key_ids = {
    "us-west-2" = "alias/golden-ami"
  }
  ami_users = ["111122223333"]
```

`kms_key_id` applies only to the build region. Each region in `ami_regions` needs its own entry in `region_kms_key_ids`, naming a key that exists in that region. The key policy on each one has to grant the other account `kms:DescribeKey`, `kms:Decrypt`, `kms:ReEncrypt*`, `kms:GenerateDataKey*` and `kms:CreateGrant`.

`ami_org_arns` does the same job as `ami_users` for a whole AWS Organization. It takes ARNs in the form `arn:aws:organizations::111122223333:organization/o-abc123`, so new accounts in the organization can launch the image without anyone editing a list. `ami_ou_arns` narrows that to an organizational unit. The same CMK rule applies to both.

This lab stops at validation, because a CMK costs $1 a month. If you have a second account and CMKs you already pay for in both regions, add those lines with your own key aliases and account ID, and the build in the next step shares the AMI as it's created.

### 3. Build

```bash
packer build .
```

This build does more than PKR-101's. After the provisioners finish, Packer creates the temporary AMI, then makes the encrypted copy in us-east-1 and the copy to us-west-2 at the same time. For an image this small each copy takes a minute or two, and bigger images take longer. Plan on six to seven minutes a build.

The lines to look for after the smoke test are `Copying/Encrypting AMI (ami-...) to other regions...` followed by a `Copying to:` line for each region, the build region included, then `Enabling deprecation on AMI (ami-...) in region "..."` once per region, the tagging of each AMI and snapshot, and `Deregistering the AMI and deleting unencrypted temporary AMIs and snapshots`.

The last lines name one AMI per region:

```text
==> Builds finished. The artifacts of successful builds are:
--> amazon-ebs.web: AMIs were created:
us-east-1: ami-0123456789abcdef0
us-west-2: ami-0fedcba9876543210
```

Your IDs will be different. Because the manifest post-processor passes the artifact through, you see this block twice. Now read the manifest:

```bash
jq . manifest.json
```

It has this shape:

```json
{
  "builds": [
    {
      "name": "web",
      "builder_type": "amazon-ebs",
      "build_time": 1766150000,
      "files": null,
      "artifact_id": "us-east-1:ami-0123456789abcdef0,us-west-2:ami-0fedcba9876543210",
      "packer_run_uuid": "5f0c5b1e-0000-0000-0000-000000000000",
      "custom_data": null
    }
  ],
  "last_run_uuid": "5f0c5b1e-0000-0000-0000-000000000000"
}
```

Two details matter for anything that parses this file. `artifact_id` is a single string of `region:ami-id` pairs joined by commas, sorted by region. And `builds` is a history: each `packer build` appends an entry instead of replacing the file, so the current build is the one whose `packer_run_uuid` matches `last_run_uuid`.

### 4. Publish the AMI ID

A manifest on your laptop helps nobody else. Put the ID somewhere every consumer can read it: an SSM parameter with a fixed name. Parameter Store is regional, like AMIs, so each region gets a parameter with the same name holding that region's AMI ID.

Create `publish-ami.sh`:

```bash
#!/usr/bin/env bash
# Publish the AMI IDs from the latest Packer build to SSM Parameter Store.
# Writes one parameter per region, each holding that region's AMI ID.
#
# Usage: ./publish-ami.sh [manifest-file] [parameter-name]
set -euo pipefail

MANIFEST="${1:-manifest.json}"
PARAMETER="${2:-/labs/pkr-201/ami/latest}"

if [[ ! -f "$MANIFEST" ]]; then
  echo "No manifest at $MANIFEST. Run 'packer build .' first." >&2
  exit 1
fi

# The manifest keeps every past build. Take the one from the most recent run.
# Its artifact_id looks like "us-east-1:ami-0abc,us-west-2:ami-0def".
artifact_id=$(jq -r '
  .last_run_uuid as $run
  | [.builds[] | select(.packer_run_uuid == $run)]
  | last
  | .artifact_id // empty
' "$MANIFEST")

if [[ -z "$artifact_id" ]]; then
  echo "No build from the latest run found in $MANIFEST." >&2
  exit 1
fi

echo "$artifact_id" | tr ',' '\n' | while IFS=: read -r region ami; do
  if [[ ! "$ami" =~ ^ami-[0-9a-f]+$ ]]; then
    echo "Unexpected artifact entry '$region:$ami' in $MANIFEST." >&2
    exit 1
  fi

  echo "$region: $PARAMETER = $ami"
  aws ssm put-parameter \
    --region "$region" \
    --name "$PARAMETER" \
    --type String \
    --data-type "aws:ec2:image" \
    --value "$ami" \
    --overwrite \
    --output text --query 'Version' >/dev/null

  aws ssm add-tags-to-resource \
    --region "$region" \
    --resource-type Parameter \
    --resource-id "$PARAMETER" \
    --tags Key=Project,Value=cloud-engineering-labs Key=Environment,Value=dev Key=Lab,Value=pkr-201
done
```

The `jq` filter picks the build from the latest run, and the loop splits `artifact_id` on commas, then on the colon. `--data-type "aws:ec2:image"` tells Parameter Store the value is an AMI ID. It checks that the AMI exists before accepting the value, and EC2 requires that data type before a launch template can reference the parameter. `--overwrite` makes the script safe to run after every build. Tagging is a separate call because `put-parameter` won't accept `--tags` and `--overwrite` together.

Run it:

```bash
chmod +x publish-ami.sh
./publish-ami.sh
```

You should see one line per region, each with the parameter name and the AMI ID for that region.

### 5. Resolve the AMI as a consumer

Anything that needs the current image now asks for the parameter by name:

```bash
aws ssm get-parameter \
  --region us-east-1 \
  --name /labs/pkr-201/ami/latest \
  --query 'Parameter.Value' \
  --output text
```

The output is the us-east-1 AMI ID from your build. Run it with `--region us-west-2` and you get the other one.

You don't deploy anything in this step. The two snippets below are the forms you'll use in later labs, and they behave differently.

A launch template can take the parameter in place of an AMI ID:

```json
{
  "ImageId": "resolve:ssm:/labs/pkr-201/ami/latest",
  "InstanceType": "t3.micro"
}
```

EC2 looks up the parameter each time an instance launches. Publish a new AMI and the next instance an Auto Scaling group starts uses it, with no change to the launch template. That's convenient, and it also means a bad image rolls out without a deploy, so the parameter should only be updated by a build that passed its smoke test.

Terraform can read the same parameter with a data source:

```hcl
data "aws_ssm_parameter" "web_ami" {
  name = "/labs/pkr-201/ami/latest"
}

resource "aws_launch_template" "web" {
  name_prefix   = "web-"
  image_id      = data.aws_ssm_parameter.web_ami.insecure_value
  instance_type = "t3.micro"
}
```

Here the lookup happens at plan time. A new AMI shows up as a change in the next `terraform plan`, and nothing moves until someone applies it. `insecure_value` is the same string as `value` without the sensitive marking, which would otherwise hide the AMI ID in plan output.

### 6. Build again, then prune

Retention needs more than one AMI to work on. Run the build and publish a second time:

```bash
packer build .
./publish-ami.sh
```

You now have two AMIs in each region, and the parameter points at the newer one. Create `prune-amis.sh`:

```bash
#!/usr/bin/env bash
# Keep the newest N AMIs tagged Lab=pkr-201 in each region. Deregister the
# rest and delete their snapshots.
#
# Prints what it would remove and changes nothing unless you pass --delete.
#
# Usage: ./prune-amis.sh [--keep N] [--delete]
set -euo pipefail

REGIONS=(us-east-1 us-west-2)
LAB_TAG="pkr-201"
KEEP=2
DELETE=false

usage() {
  echo "Usage: $0 [--keep N] [--delete]" >&2
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --keep)
      [[ $# -ge 2 ]] || usage
      KEEP="$2"
      shift 2
      ;;
    --delete)
      DELETE=true
      shift
      ;;
    *)
      usage
      ;;
  esac
done

if [[ ! "$KEEP" =~ ^[0-9]+$ ]]; then
  echo "--keep takes a whole number, got '$KEEP'." >&2
  exit 2
fi

for region in "${REGIONS[@]}"; do
  images=$(aws ec2 describe-images \
    --region "$region" \
    --owners self \
    --filters "Name=tag:Lab,Values=$LAB_TAG" \
    --output json)

  # Newest first. Everything after the first $KEEP rows is expired.
  # Each row: AMI ID, creation date, comma-separated snapshot IDs.
  expired=$(echo "$images" | jq -r --argjson keep "$KEEP" '
    .Images
    | sort_by(.CreationDate)
    | reverse
    | .[$keep:][]
    | [
        .ImageId,
        .CreationDate,
        ([.BlockDeviceMappings[]?.Ebs.SnapshotId // empty] | join(","))
      ]
    | @tsv
  ')

  total=$(echo "$images" | jq '.Images | length')
  echo "$region: $total AMIs tagged Lab=$LAB_TAG, keeping the newest $KEEP"

  if [[ -z "$expired" ]]; then
    continue
  fi

  while IFS=$'\t' read -r ami created snapshots; do
    if [[ "$DELETE" != true ]]; then
      echo "  would deregister $ami ($created) and delete ${snapshots:-no snapshots}"
      continue
    fi

    echo "  deregistering $ami ($created)"
    aws ec2 deregister-image --region "$region" --image-id "$ami" >/dev/null

    echo "$snapshots" | tr ',' '\n' | while read -r snapshot; do
      [[ -n "$snapshot" ]] || continue
      echo "  deleting $snapshot"
      aws ec2 delete-snapshot --region "$region" --snapshot-id "$snapshot"
    done
  done <<<"$expired"
done

if [[ "$DELETE" != true ]]; then
  echo "Dry run. Nothing was changed. Run again with --delete to remove the AMIs listed."
fi
```

For each region the script lists your AMIs tagged `Lab=pkr-201`, sorts them newest first by `CreationDate`, skips the first N and treats the rest as expired. It reads the snapshot IDs from the AMI's block device mappings before deregistering, because once the AMI is gone nothing links it to its snapshots. The tag filter and `--owners self` are the safety boundary: the script can't touch an image it didn't find by this lab's tag in your own account.

Without `--delete` it only prints. Start there:

```bash
chmod +x prune-amis.sh
./prune-amis.sh --keep 1
```

You should see, for each region, a count of 2 AMIs and one "would deregister" line naming the older AMI and its snapshot, then a closing line saying nothing was changed. Check that the AMI it names is not the one from step 5. Then do it for real:

```bash
./prune-amis.sh --keep 1 --delete
```

Each region prints one "deregistering" line and one "deleting" line. Run the dry run again and it reports 1 AMI per region with nothing to remove.

## Verify

Describe the images in both regions:

```bash
for region in us-east-1 us-west-2; do
  aws ec2 describe-images \
    --region "$region" \
    --owners self \
    --filters "Name=tag:Lab,Values=pkr-201" \
    --query 'Images[].{id:ImageId,name:Name,state:State,encrypted:BlockDeviceMappings[0].Ebs.Encrypted,deprecates:DeprecationTime}' \
    --output table
done
```

You should see one table per region, each holding a single image. With one image per call the AWS CLI prints the table vertically, one line per field, instead of a row under column headers. The two images have the same name and different AMI IDs, state `available`, `True` for encrypted, and a deprecation time 30 days after your second build.

Confirm which key encrypted the snapshots:

```bash
for region in us-east-1 us-west-2; do
  aws ec2 describe-snapshots \
    --region "$region" \
    --owner-ids self \
    --filters "Name=tag:Lab,Values=pkr-201" \
    --query 'Snapshots[].{id:SnapshotId,encrypted:Encrypted,key:KmsKeyId}' \
    --output table
done
```

One snapshot per region, encrypted, each with a KMS key ARN in its own region. The two ARNs differ because each region has its own `aws/ebs` key.

Read the parameter in both regions and compare it with the image tables:

```bash
for region in us-east-1 us-west-2; do
  aws ssm get-parameter \
    --region "$region" \
    --name /labs/pkr-201/ami/latest \
    --query 'Parameter.{value:Value,type:DataType,version:Version}' \
    --output table
done
```

Each value should match that region's AMI ID, the type should be `aws:ec2:image`, and the version should be 2, one for each time you published.

## Cleanup

Remove every AMI and snapshot the lab made. `--keep 0` expires everything, so read the dry run first:

```bash
./prune-amis.sh --keep 0
./prune-amis.sh --keep 0 --delete
```

Delete the parameter in both regions and the local manifest:

```bash
for region in us-east-1 us-west-2; do
  aws ssm delete-parameter --region "$region" --name /labs/pkr-201/ami/latest
done

rm -f manifest.json
```

Prove it's all gone:

```bash
for region in us-east-1 us-west-2; do
  echo "$region"
  aws ec2 describe-images --region "$region" --owners self \
    --filters "Name=tag:Lab,Values=pkr-201" --query 'Images[].ImageId'

  aws ec2 describe-snapshots --region "$region" --owner-ids self \
    --filters "Name=tag:Lab,Values=pkr-201" --query 'Snapshots[].SnapshotId'

  aws ssm describe-parameters --region "$region" \
    --parameter-filters "Key=Name,Values=/labs/pkr-201/ami/latest" \
    --query 'Parameters[].Name'
done
```

Every command should print an empty list, six in total.

If a build was interrupted during the copy stage, Packer may have left the temporary unencrypted AMI behind in us-east-1. It has a random seven-character name and carries the build's `run_tags`, including `Lab=pkr-201`, so the prune command above removes it and the checks would have listed it. Check for a leftover build instance and `packer-` IAM role the same way PKR-101's cleanup describes.

## Going further

- Make the prune script refuse to delete an AMI that's still in use: the one the SSM parameter points to, and any that a running instance or a launch template version references.
- Run the build, publish and prune steps from a pipeline with OIDC credentials, so the parameter is only ever written by a build that passed. The CICD track covers the credentials.
- Keep the previous AMI ID in a second parameter such as `/labs/pkr-201/ami/previous` so a rollback is one `put-parameter` call.
- Replace the fixed 30 days with a variable, and decide how the deprecation window should relate to your retention count. What happens if AMIs are pruned before they're deprecated, or deprecated long before they're pruned?
- Add `deregistration_protection` to the template and see what the prune script does when it meets a protected AMI.
- Read about [Amazon Data Lifecycle Manager](https://docs.aws.amazon.com/ebs/latest/userguide/snapshot-lifecycle.html) and EC2 Image Builder lifecycle policies, and compare what they'd give you against the script you just wrote.
- If your organization uses a CMK for EBS, write the key policy statement that lets a second account launch from the shared AMI, and work out why `kms:CreateGrant` is on the list.
