#!/usr/bin/env bash
# Fills in the server's public IP address wherever it is needed (hostnames like dev.<ip>.sslip.io).
# Usage: ./scripts/configure.sh <server-public-ip>
set -euo pipefail
[ $# -eq 1 ] || { echo "Usage: $0 <server-public-ip>"; exit 1; }
IP="$1"
for f in $(grep -rl '__SERVER_IP__' apps argocd || true); do
  sed -i.bak -e "s/__SERVER_IP__/$IP/g" "$f"
  rm -f "$f.bak"
done
echo "Done. Check the result with: git diff"
