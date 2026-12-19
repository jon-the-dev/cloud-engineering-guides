#!/usr/bin/env bash
# Request the site every two seconds and print the status code. Ctrl-C to stop.
set -euo pipefail

url=${1:?usage: traffic.sh https://dxxxxxxxxxxxxx.cloudfront.net}

while true; do
  code=$(curl --silent --output /dev/null --write-out '%{http_code}' "$url" || true)
  printf '%s %s\n' "$(date -u +%H:%M:%S)" "$code"
  sleep 2
done
