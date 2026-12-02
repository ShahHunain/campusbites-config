#!/usr/bin/env bash
# Clears a deployment that is waiting for a setup job that can never finish.
# Run it ON THE SERVER:
#   curl -fsSL https://raw.githubusercontent.com/ShahHunain/campusbites-config/main/scripts/unstick.sh | bash -s -- dev
# (use "prod" instead of "dev" for production). It deletes only the stuck setup job, and asks Argo CD to look at Git again.
# Nothing here touches the database or its data.
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
ENV_NAME="${1:-}"
case "$ENV_NAME" in
  dev | prod) ;;
  *) echo "Usage: ... | bash -s -- dev    (or prod)"; exit 1 ;;
esac
NS="campusbites-$ENV_NAME"
APP="campusbites-$ENV_NAME"

echo "1. Before:"
kubectl -n argocd get application "$APP" -o custom-columns=NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,OP:.status.operationState.phase 2>&1

echo "2. Asking Argo CD to stop the sync that is waiting (best effort; if it still shows Syncing afterwards, use the TERMINATE button in the Argo CD page)"
kubectl -n argocd patch application "$APP" --type merge -p '{"status":{"operationState":{"phase":"Terminating"}}}' 2>&1 | tail -1

echo "3. Deleting the stuck setup job (Argo CD recreates it from Git with the right image)"
kubectl -n "$NS" delete job campusbites-migrate --ignore-not-found 2>&1

echo "4. Asking Argo CD to re-read Git now"
kubectl -n argocd annotate application "$APP" argocd.argoproj.io/refresh=hard --overwrite 2>&1

echo "5. Waiting 30 seconds, then showing the result"
sleep 30
kubectl -n argocd get application "$APP" -o custom-columns=NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,OP:.status.operationState.phase 2>&1
kubectl -n "$NS" get pods 2>&1
echo
echo "If SYNC is still OutOfSync or OP is still Running, wait two minutes and run doctor.sh. It tells you what to do next."
