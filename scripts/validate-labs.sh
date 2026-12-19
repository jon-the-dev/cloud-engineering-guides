#!/usr/bin/env bash
# Format-check, validate and lint every Terraform directory under labs/.
set -euo pipefail

cd "$(dirname "$0")/../labs"

tf_dirs=$(find . -name '*.tf' -not -path '*/.terraform/*' -exec dirname {} \; | sort -u)

if [ -z "${tf_dirs}" ]; then
  echo "No Terraform found under labs/, nothing to validate."
  exit 0
fi

terraform fmt -check -recursive -diff .

while IFS= read -r dir; do
  echo "==> terraform validate ${dir}"
  terraform -chdir="${dir}" init -backend=false -input=false >/dev/null
  terraform -chdir="${dir}" validate
done <<<"${tf_dirs}"

tflint --recursive
