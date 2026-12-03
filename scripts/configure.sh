#!/usr/bin/env bash
# Writes the server's public IP address into every web address of the AWS setup
# (dev.<ip>.sslip.io, app.<ip>.sslip.io, grafana.<ip>.sslip.io, argocd.<ip>.sslip.io).
# Use it after Terraform created a NEW server with a different IP. argocd/local (127.0.0.1) is not touched.
# Usage: ./scripts/configure.sh <server-public-ip>      then check with: git diff
set -euo pipefail
[ $# -eq 1 ] || { echo "Usage: $0 <server-public-ip>"; exit 1; }
IP="$1"
echo "$IP" | grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || { echo "'$IP' is not an IPv4 address"; exit 1; }
FILES=$(grep -rlE '__SERVER_IP__|([0-9]{1,3}\.){3}[0-9]{1,3}\.sslip\.io' apps argocd/apps platform || true)
for f in $FILES; do
  sed -i.bak -E -e "s/__SERVER_IP__/$IP/g" -e "s/\b([a-z]+)\.([0-9]{1,3}\.){3}[0-9]{1,3}\.sslip\.io/\1.$IP.sslip.io/g" "$f"
  rm -f "$f.bak"
done
echo "Updated: $FILES"
echo "Done. Check the result with: git diff"
