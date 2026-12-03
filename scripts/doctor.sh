#!/usr/bin/env bash
# CampusBites health report. Run it ON THE SERVER (after: ssh -i ~/.ssh/campusbites ubuntu@SERVER_IP):
#   curl -fsSL https://raw.githubusercontent.com/ShahHunain/campusbites-config/main/scripts/doctor.sh | bash
# It only READS information and changes nothing. It prints no passwords, so the whole output is safe to paste when asking for help.
export KUBECONFIG="${KUBECONFIG:-/etc/rancher/k3s/k3s.yaml}"
section() { printf '\n=== %s ===\n' "$1"; }
have() { command -v "$1" > /dev/null 2>&1; }

if ! have kubectl; then echo "kubectl not found. Are you on the server? (the prompt should start with ubuntu@ip-)"; exit 1; fi

section "1. Server"
kubectl get nodes 2>&1
free -m | sed -n '1,2p'
df -h / | tail -1

section "2. Argo CD applications (SYNC should be Synced, HEALTH Healthy, OP should not be Running for long)"
kubectl -n argocd get applications.argoproj.io -o custom-columns=NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,OP:.status.operationState.phase,STARTED:.status.operationState.startedAt 2>&1

ADVICE=()
for ns in campusbites-dev campusbites-prod; do
  section "3. Pods in $ns"
  kubectl -n "$ns" get pods -o custom-columns=POD:.metadata.name,PHASE:.status.phase,WAITING:.status.containerStatuses[*].state.waiting.reason,IMAGE:.spec.containers[*].image 2>&1
  PODS_OUT=$(kubectl -n "$ns" get pods -o custom-columns=W:.status.containerStatuses[*].state.waiting.reason,I:.spec.containers[*].image --no-headers 2>/dev/null)
  if echo "$PODS_OUT" | grep -qE 'ImagePullBackOff|ErrImagePull'; then
    if echo "$PODS_OUT" | grep -q ':bootstrap'; then
      ADVICE+=("$ns: pods use the placeholder tag 'bootstrap'. CI has not written a real tag here yet, or Argo CD is stuck on an old sync. Dev: run unstick.sh. Prod: run the 'Promote dev to prod' workflow and merge the pull request.")
    else
      ADVICE+=("$ns: an image cannot be pulled. Most likely the GitHub package is still private (profile, Packages, package settings, change visibility to Public), or the tag does not exist.")
    fi
  fi
  if echo "$PODS_OUT" | grep -q 'CrashLoopBackOff'; then
    ADVICE+=("$ns: a pod is crashing. Run: kubectl -n $ns logs <pod name> --previous --tail=30  and read the last lines.")
  fi
  echo "-- latest warnings in $ns"
  kubectl -n "$ns" get events --field-selector type=Warning --sort-by=.lastTimestamp 2>/dev/null | tail -5
  echo "-- setup (migration) job log, last lines"
  kubectl -n "$ns" logs job/campusbites-migrate --tail=4 2>&1 | head -6
done

section "4. Monitoring (Prometheus + Grafana)"
if kubectl get namespace monitoring > /dev/null 2>&1; then
  kubectl -n monitoring get pods -o custom-columns=POD:.metadata.name,PHASE:.status.phase,READY:.status.containerStatuses[*].ready 2>&1
  GHOST=$(kubectl -n monitoring get ingress grafana -o jsonpath='{.spec.rules[0].host}' 2>/dev/null)
  [ -n "$GHOST" ] && echo "Grafana: http://$GHOST   (user admin; password: kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d)"
  kubectl -n monitoring get secret grafana-admin > /dev/null 2>&1 || ADVICE+=("monitoring: the grafana-admin secret is missing. In Argo CD open 'monitoring' and click SYNC: its first step creates the secret.")
else
  echo "Not installed yet (the 'monitoring' Argo CD application creates it)."
fi

section "5. Pod security labels (enforce should be 'restricted')"
kubectl get namespace campusbites-dev campusbites-prod -L pod-security.kubernetes.io/enforce 2>&1
for ns in campusbites-dev campusbites-prod; do
  L=$(kubectl get namespace "$ns" -o jsonpath='{.metadata.labels.pod-security\.kubernetes\.io/enforce}' 2>/dev/null)
  [ "$L" = "restricted" ] || ADVICE+=("$ns has no 'restricted' pod security label. Add it once with: kubectl label namespace $ns pod-security.kubernetes.io/enforce=restricted pod-security.kubernetes.io/warn=restricted --overwrite")
done

section "6. Web checks from the server"
for pair in "campusbites-dev:dev" "campusbites-prod:prod"; do
  ns=${pair%%:*}
  HOST=$(kubectl -n "$ns" get ingress campusbites -o jsonpath='{.spec.rules[0].host}' 2>/dev/null)
  if [ -z "$HOST" ]; then echo "$ns: no ingress yet"; continue; fi
  CODE=$(curl -s -o /dev/null -m 8 -w '%{http_code}' -H "Host: $HOST" http://localhost/api/info)
  echo "$HOST  ->  /api/info answers HTTP $CODE   (200 means this environment is up)"
  [ "$CODE" = "200" ] && curl -s -m 8 -H "Host: $HOST" http://localhost/api/info && echo
done

section "7. Stuck sync check"
for app in campusbites-dev campusbites-prod monitoring; do
  PHASE=$(kubectl -n argocd get application "$app" -o jsonpath='{.status.operationState.phase}' 2>/dev/null)
  STARTED=$(kubectl -n argocd get application "$app" -o jsonpath='{.status.operationState.startedAt}' 2>/dev/null)
  if [ "$PHASE" = "Running" ] && [ -n "$STARTED" ]; then
    MIN=$(( ( $(date +%s) - $(date -d "$STARTED" +%s 2>/dev/null || echo "$(date +%s)") ) / 60 ))
    if [ "$MIN" -ge 10 ]; then
      ADVICE+=("$app has been 'syncing' for $MIN minutes. It is stuck. In Argo CD open the app, click SYNCING, click TERMINATE, then run unstick.sh.")
    fi
  fi
done

section "WHAT TO DO NEXT"
if [ ${#ADVICE[@]} -eq 0 ]; then
  echo "Nothing looks wrong. If a page still does not open, send this whole report."
else
  for a in "${ADVICE[@]}"; do echo "* $a"; done
fi
echo
echo "unstick.sh:  curl -fsSL https://raw.githubusercontent.com/ShahHunain/campusbites-config/main/scripts/unstick.sh | bash -s -- dev"
