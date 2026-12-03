#!/usr/bin/env bash
# Creates the app namespaces and their secrets, like the Terraform bootstrap does on the AWS server.
# Random throwaway values: this is only for the temporary test cluster.
set -euo pipefail
ADMIN_PASSWORD="${E2E_ADMIN_PASSWORD:-E2eAdmin12345}"
for env in dev prod; do
  ns="campusbites-$env"
  kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f -
  # Pod Security Admission: refuse any pod that runs as root, adds capabilities or escapes its sandbox
  kubectl label namespace "$ns" --overwrite \
    pod-security.kubernetes.io/enforce=restricted \
    pod-security.kubernetes.io/warn=restricted \
    pod-security.kubernetes.io/audit=restricted
  kubectl -n "$ns" create secret generic campusbites-secrets \
    --from-literal=POSTGRES_PASSWORD="$(openssl rand -hex 16)" \
    --from-literal=JWT_SECRET="$(openssl rand -hex 32)" \
    --from-literal=SEED_ADMIN_PASSWORD="$ADMIN_PASSWORD" \
    --dry-run=client -o yaml | kubectl apply -f -
done
kubectl get ns -L pod-security.kubernetes.io/enforce
