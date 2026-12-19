#!/usr/bin/env bash
# Report whether a Terraform directory matches reality.
# Exit codes: 0 no drift, 2 drift or pending changes, 1 the plan failed.
set -uo pipefail

dir="${1:?usage: drift-check.sh <terraform directory>}"

terraform -chdir="${dir}" plan -detailed-exitcode -input=false -lock=false -no-color >/dev/null
status=$?

case "${status}" in
  0) echo "OK     ${dir}: no changes" ;;
  2) echo "DRIFT  ${dir}: plan is not empty, run terraform plan there to see why" ;;
  *) echo "ERROR  ${dir}: terraform plan failed" ;;
esac

exit "${status}"
