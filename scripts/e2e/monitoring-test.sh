#!/usr/bin/env bash
# Monitoring checks: Prometheus scrapes the app, the database exporter and Argo CD; the alert rules are loaded;
# Grafana answers through the ingress, accepts the generated admin password and has both CampusBites dashboards.
set -uo pipefail
FAILED=0
ok() { echo "  ok: $1"; }
bad() { echo "  FAILED: $1"; FAILED=1; }

kubectl -n monitoring port-forward svc/monitoring-prometheus 9090:9090 >/dev/null 2>&1 &
PF1=$!
kubectl -n monitoring port-forward svc/monitoring-grafana 3000:80 >/dev/null 2>&1 &
PF2=$!
trap 'kill $PF1 $PF2 2>/dev/null' EXIT
sleep 5

# q <promql> -> prints the first value of the result (empty if no result)
q() { curl -s -m 10 --get http://localhost:9090/api/v1/query --data-urlencode "query=$1" | python3 -c 'import json,sys; r=json.load(sys.stdin)["data"]["result"]; print(r[0]["value"][1] if r else "")' 2>/dev/null; }

# Generate some API traffic so the request metrics exist, then give Prometheus time to scrape (15-30s intervals)
for i in $(seq 1 20); do curl -s -o /dev/null http://dev.127.0.0.1.sslip.io/api/menu; done

check() { # check <description> <promql that must return a value >= 1>
  local v=""
  for i in $(seq 1 24); do v=$(q "$2"); [ -n "$v" ] && [ "${v%%.*}" -ge 1 ] 2>/dev/null && break; v=""; sleep 5; done
  if [ -n "$v" ]; then ok "$1 ($v)"; else bad "$1  [query: $2]"; fi
}
echo "Prometheus"
check "backend targets up in dev and prod"        'sum(up{job="backend", namespace=~"campusbites-.*"})'
check "database exporter targets up"              'sum(up{job="postgres-exporter"})'
check "PostgreSQL reachable from the exporter"    'min(pg_up{namespace=~"campusbites-.*"})'
check "API request metrics recorded"              'sum(http_request_duration_seconds_count{namespace="campusbites-dev"})'
check "Argo CD application metrics"               'count(argocd_app_info)'
check "kube-state-metrics sees the deployments"   'count(kube_deployment_status_replicas_available{namespace=~"campusbites-.*"})'
check "container CPU metrics (cAdvisor)"          'count(container_cpu_usage_seconds_total{namespace=~"campusbites-.*", container!=""})'
RULES=$(curl -s -m 10 http://localhost:9090/api/v1/rules | python3 -c 'import json,sys; g=json.load(sys.stdin)["data"]["groups"]; print(sum(1 for x in g if x["name"].startswith("campusbites.")))' 2>/dev/null)
if [ "${RULES:-0}" -ge 3 ]; then ok "CampusBites alert rule groups loaded ($RULES)"; else bad "CampusBites alert rules not loaded"; fi
FIRING=$(curl -s -m 10 http://localhost:9090/api/v1/alerts | python3 -c 'import json,sys; a=json.load(sys.stdin)["data"]["alerts"]; print(" ".join(sorted({x["labels"]["alertname"] for x in a if x["state"]=="firing" and x["labels"]["alertname"].startswith(("CampusBites","ArgoCD"))})))' 2>/dev/null)
if [ -z "$FIRING" ]; then ok "no CampusBites or Argo CD alert is firing"; else bad "alerts firing: $FIRING"; fi

echo "Grafana"
C=$(curl -s -o /dev/null -w '%{http_code}' -m 10 http://grafana.127.0.0.1.sslip.io/api/health)
if [ "$C" = "200" ]; then ok "Grafana answers through the ingress"; else bad "Grafana ingress returned HTTP $C"; fi
PW=$(kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d)
if [ "${#PW}" -ge 20 ]; then ok "admin password was generated in the cluster (${#PW} characters, not in Git)"; else bad "grafana-admin secret missing or too short"; fi
C=$(curl -s -o /dev/null -w '%{http_code}' -m 10 -u "admin:wrong-password" http://localhost:3000/api/search)
if [ "$C" = "401" ]; then ok "a wrong password is refused"; else bad "wrong password gave HTTP $C"; fi
FOUND=$(curl -s -m 10 -u "admin:$PW" "http://localhost:3000/api/search?query=CampusBites&type=dash-db" | python3 -c 'import json,sys; print("\n".join(sorted(d["title"] for d in json.load(sys.stdin))))' 2>/dev/null)
N=$(printf '%s' "$FOUND" | grep -c . || true)
if [ "$N" -ge 2 ]; then ok "dashboards loaded: $(echo $FOUND | tr '\n' ',')"; else bad "expected 2 CampusBites dashboards, found $N"; fi
DS=$(curl -s -m 10 -u "admin:$PW" http://localhost:3000/api/datasources | python3 -c 'import json,sys; print(",".join(d["type"] for d in json.load(sys.stdin)))' 2>/dev/null)
if echo "$DS" | grep -q prometheus; then ok "Prometheus data source configured"; else bad "no Prometheus data source ($DS)"; fi

echo
if [ "$FAILED" = 0 ]; then echo "All monitoring checks passed."; else echo "Some monitoring checks FAILED."; fi
exit $FAILED
