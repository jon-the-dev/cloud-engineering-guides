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
