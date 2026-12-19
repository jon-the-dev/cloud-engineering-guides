#!/usr/bin/env bash
# Format-check, validate and lint every Terraform and Packer directory under labs/,
# and shellcheck every lab script.
set -euo pipefail

cd "$(dirname "$0")/../labs"

tf_dirs=$(find . -name '*.tf' -not -path '*/.terraform/*' -exec dirname {} \; | sort -u)

terraform fmt -check -recursive -diff .

while IFS= read -r dir; do
  echo "==> terraform validate ${dir}"
  terraform -chdir="${dir}" init -backend=false -input=false >/dev/null
  terraform -chdir="${dir}" validate
done <<<"${tf_dirs}"

tflint --recursive

packer fmt -check -recursive -diff .

pkr_dirs=$(find . -name '*.pkr.hcl' -exec dirname {} \; | sort -u)

# Variables with no default need a value before Packer will validate. A lab
# that has them ships placeholders in example.pkrvars.hcl. pkr-103 has only
# project_id, supplied here. Packer ignores PKR_VAR_ names a template doesn't declare.
export PKR_VAR_project_id="example-project"

while IFS= read -r dir; do
  echo "==> packer validate ${dir}"
  # Run from the lab directory: templates name their scripts by relative path.
  (
    cd "${dir}"
    packer init . >/dev/null
    if [ -f example.pkrvars.hcl ]; then
      packer validate -var-file=example.pkrvars.hcl .
    else
      packer validate .
    fi
  )
done <<<"${pkr_dirs}"

find . -name '*.sh' -print0 | xargs -0 shellcheck
