#!/usr/bin/env bash
# Self-healing: make two changes by hand that Git does not know about, and check that Argo CD undoes both.
#   1. delete the dev backend Deployment       -> Argo CD must recreate it
#   2. scale the dev frontend to 0 replicas    -> Argo CD must put back the replica count from Git
set -euo pipefail
NS=campusbites-dev
WANT_BACKEND=$(kubectl -n $NS get deployment backend -o jsonpath='{.spec.replicas}')
WANT_FRONTEND=$(kubectl -n $NS get deployment frontend -o jsonpath='{.spec.replicas}')
echo "Git says: backend $WANT_BACKEND replica(s), frontend $WANT_FRONTEND replica(s)"

kubectl -n $NS delete deployment backend --wait=true
kubectl -n $NS scale deployment frontend --replicas=0
T0=$(date +%s)

for i in $(seq 1 60); do
  B=$(kubectl -n $NS get deployment backend -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)
  F=$(kubectl -n $NS get deployment frontend -o jsonpath='{.spec.replicas}/{.status.readyReplicas}' 2>/dev/null || true)
  if [ "${B:-0}" = "$WANT_BACKEND" ] && [ "$F" = "$WANT_FRONTEND/$WANT_FRONTEND" ]; then
    echo "ok: Argo CD recreated the backend and restored the frontend in $(( $(date +%s) - T0 ))s"
    kubectl -n argocd get applications.argoproj.io campusbites-dev
    exit 0
  fi
  sleep 5
done
echo "FAILED: the cluster did not return to the state in Git within 5 minutes"
kubectl -n $NS get deployments
exit 1
