#!/usr/bin/env bash
# Fails the build unless nginx serves the lab page.
set -euo pipefail

sudo systemctl start nginx
curl --fail --silent --retry 5 --retry-connrefused http://localhost/ | grep 'Baked by Packer'
