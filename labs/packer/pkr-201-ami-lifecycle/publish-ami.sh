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
