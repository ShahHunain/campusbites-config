#!/usr/bin/env bash
# Waits until every named Argo CD Application is Synced and Healthy.
#   bash scripts/e2e/wait-for-apps.sh <timeout-seconds> <app> [<app> ...]
set -uo pipefail
TIMEOUT="$1"; shift
START=$(date +%s); LAST=0
while true; do
  ALL_OK=1
  for app in "$@"; do
    S=$(kubectl -n argocd get applications.argoproj.io "$app" -o jsonpath='{.status.sync.status}/{.status.health.status}' 2>/dev/null)
    [ "$S" = "Synced/Healthy" ] || ALL_OK=0
  done
  NOW=$(date +%s)
  if [ "$ALL_OK" = 1 ]; then
    echo "All applications are Synced and Healthy after $((NOW - START))s:"
    kubectl -n argocd get applications.argoproj.io
    exit 0
  fi
  if [ $((NOW - LAST)) -ge 30 ]; then
    LAST=$NOW
    echo "--- $((NOW - START))s"
    kubectl -n argocd get applications.argoproj.io 2>/dev/null || echo "(no applications yet)"
  fi
  if [ $((NOW - START)) -ge "$TIMEOUT" ]; then
    echo "Timed out after ${TIMEOUT}s. Application conditions and operation state:"
    for app in "$@"; do
      echo "== $app"
      kubectl -n argocd get applications.argoproj.io "$app" -o jsonpath='{.status.conditions}{"\n"}{.status.operationState.message}{"\n"}' 2>/dev/null
      kubectl -n argocd get applications.argoproj.io "$app" -o jsonpath='{range .status.resources[?(@.health.status!="Healthy")]}{.kind}/{.name}: {.status} {.health.status} {.health.message}{"\n"}{end}' 2>/dev/null
    done
    exit 1
  fi
  sleep 5
done
