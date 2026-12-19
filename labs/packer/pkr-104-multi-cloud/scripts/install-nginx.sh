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
