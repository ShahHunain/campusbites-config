"""Generates the CampusBites Grafana dashboards (JSON) for the config repo.
usage: python gen_dashboards.py <output-dir>
"""
import json
import sys
from pathlib import Path

DS = {"type": "prometheus", "uid": "${datasource}"}
NS = 'namespace=~"$namespace"'

_id = [0]


def nid():
    _id[0] += 1
    return _id[0]


def target(expr, legend="", instant=False, fmt=None, ref="A"):
    t = {"datasource": DS, "expr": expr, "legendFormat": legend or "__auto", "refId": ref}
    if instant:
        t["instant"] = True
        t["range"] = False
    if fmt:
        t["format"] = fmt
    return t


def row(title, y):
    return {"type": "row", "title": title, "id": nid(), "collapsed": False, "panels": [], "gridPos": {"h": 1, "w": 24, "x": 0, "y": y}}


def stat(title, expr, x, y, w=4, h=4, unit="none", thresholds=None, legend="", desc="", mappings=None, decimals=None):
    steps = thresholds or [{"color": "green", "value": None}]
    p = {
        "type": "stat", "title": title, "id": nid(), "datasource": DS, "description": desc,
        "gridPos": {"h": h, "w": w, "x": x, "y": y},
        "targets": [target(expr, legend, instant=True)],
        "fieldConfig": {"defaults": {"unit": unit, "thresholds": {"mode": "absolute", "steps": steps},
                                     "color": {"mode": "thresholds"}, "mappings": mappings or []}, "overrides": []},
        "options": {"reduceOptions": {"calcs": ["lastNotNull"], "fields": "", "values": False},
                    "colorMode": "background", "graphMode": "none", "textMode": "auto", "justifyMode": "auto",
                    "orientation": "auto", "wideLayout": True, "showPercentChange": False},
    }
    if decimals is not None:
        p["fieldConfig"]["defaults"]["decimals"] = decimals
    return p


def ts(title, targets, x, y, w=12, h=8, unit="none", desc="", stack=False, min0=True):
    custom = {"drawStyle": "line", "lineWidth": 2, "fillOpacity": 15, "showPoints": "never", "spanNulls": True,
              "stacking": {"mode": "normal" if stack else "none", "group": "A"}}
    d = {"unit": unit, "custom": custom, "color": {"mode": "palette-classic"}}
    if min0:
        d["min"] = 0
    return {
        "type": "timeseries", "title": title, "id": nid(), "datasource": DS, "description": desc,
        "gridPos": {"h": h, "w": w, "x": x, "y": y},
        "targets": [target(e, l, ref=chr(65 + i)) for i, (e, l) in enumerate(targets)],
        "fieldConfig": {"defaults": d, "overrides": []},
        "options": {"legend": {"displayMode": "list", "placement": "bottom", "showLegend": True},
                    "tooltip": {"mode": "multi", "sort": "desc"}},
    }


def table(title, expr, x, y, w=24, h=8, desc="", columns=None, overrides=None):
    org = {"excludeByName": {"Time": True, "Value": True, "__name__": True, "job": True, "instance": True,
                             "container": True, "endpoint": True, "service": True, "pod": True, "namespace": True,
                             "project": True, "repo": True, "dest_server": True, "autosync_enabled": True,
                             "operation": True}, "renameByName": columns or {}}
    return {
        "type": "table", "title": title, "id": nid(), "datasource": DS, "description": desc,
        "gridPos": {"h": h, "w": w, "x": x, "y": y},
        "targets": [target(expr, instant=True, fmt="table")],
        "transformations": [{"id": "organize", "options": org}],
        "fieldConfig": {"defaults": {"custom": {"align": "auto", "cellOptions": {"type": "auto"}}}, "overrides": overrides or []},
        "options": {"showHeader": True, "cellHeight": "sm"},
    }


def templating(with_namespace=True):
    lst = [{
        "name": "datasource", "label": "Data source", "type": "datasource", "query": "prometheus",
        "current": {}, "hide": 0, "refresh": 1, "regex": "", "includeAll": False, "multi": False, "options": [],
    }]
    if with_namespace:
        lst.append({
            "name": "namespace", "label": "Environment", "type": "custom",
            "query": "campusbites-dev,campusbites-prod",
            "current": {"selected": True, "text": ["All"], "value": ["$__all"]},
            "includeAll": True, "multi": True, "allValue": "campusbites-.*", "hide": 0,
            "options": [], "skipUrlSync": False,
        })
    return {"list": lst}


def dashboard(uid, title, panels, desc, with_namespace=True, refresh="10s"):
    return {
        "uid": uid, "title": title, "description": desc, "tags": ["campusbites"], "editable": True,
        "graphTooltip": 1, "refresh": refresh, "schemaVersion": 39, "version": 1, "timezone": "browser",
        "time": {"from": "now-1h", "to": "now"}, "templating": templating(with_namespace),
        "annotations": {"list": []}, "links": [], "panels": panels,
    }


RED = [{"color": "red", "value": None}, {"color": "green", "value": 1}]
UPDOWN = [{"type": "value", "options": {"0": {"text": "DOWN", "color": "red"}, "1": {"text": "UP", "color": "green"}}}]


def app_dashboard():
    _id[0] = 0
    p = []
    y = 0
    p.append(row("Is the application healthy?", y)); y += 1
    p.append(stat("Backend pods ready", f'sum(kube_deployment_status_replicas_available{{{NS}, deployment="backend"}})', 0, y, thresholds=RED,
                  desc="Backend pods that pass their readiness check (kube-state-metrics)"))
    p.append(stat("Frontend pods ready", f'sum(kube_deployment_status_replicas_available{{{NS}, deployment="frontend"}})', 4, y, thresholds=RED))
    p.append(stat("Database", f'min(pg_up{{{NS}}})', 8, y, thresholds=RED, mappings=UPDOWN,
                  desc="pg_up from postgres-exporter: can the exporter log in and query PostgreSQL?"))
    p.append(stat("Requests / second", f'sum(rate(http_request_duration_seconds_count{{{NS}}}[5m]))', 12, y, unit="reqps", decimals=2))
    p.append(stat("Server errors (5xx)", f'100 * sum(rate(http_request_duration_seconds_count{{{NS}, status_code=~"5.."}}[5m])) / clamp_min(sum(rate(http_request_duration_seconds_count{{{NS}}}[5m])), 0.001)',
                  16, y, unit="percent", decimals=2,
                  thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 1}, {"color": "red", "value": 5}]))
    p.append(stat("95th percentile latency", f'histogram_quantile(0.95, sum by (le) (rate(http_request_duration_seconds_bucket{{{NS}}}[5m])))',
                  20, y, unit="s", decimals=3,
                  thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 0.3}, {"color": "red", "value": 1}]))
    y += 4

    p.append(row("Traffic: request rate, errors, latency", y)); y += 1
    p.append(ts("Requests per second by route", [(f'sum by (route) (rate(http_request_duration_seconds_count{{{NS}, route!="unmatched"}}[2m]))', "{{route}}")],
                0, y, unit="reqps", desc="Every API request, grouped by the Express route pattern"))
    p.append(ts("Responses by status code", [(f'sum by (status_code) (rate(http_request_duration_seconds_count{{{NS}}}[2m]))', "{{status_code}}")],
                12, y, unit="reqps", stack=True, desc="4xx are client errors (bad login, validation), 5xx are server errors"))
    y += 8
    p.append(ts("Latency percentiles", [
        (f'histogram_quantile(0.50, sum by (le) (rate(http_request_duration_seconds_bucket{{{NS}}}[5m])))', "p50"),
        (f'histogram_quantile(0.95, sum by (le) (rate(http_request_duration_seconds_bucket{{{NS}}}[5m])))', "p95"),
        (f'histogram_quantile(0.99, sum by (le) (rate(http_request_duration_seconds_bucket{{{NS}}}[5m])))', "p99"),
    ], 0, y, unit="s"))
    p.append(ts("Error rate by environment (%)", [
        (f'100 * sum by (namespace) (rate(http_request_duration_seconds_count{{{NS}, status_code=~"5.."}}[5m])) / clamp_min(sum by (namespace) (rate(http_request_duration_seconds_count{{{NS}}}[5m])), 0.001)', "5xx {{namespace}}"),
        (f'100 * sum by (namespace) (rate(http_request_duration_seconds_count{{{NS}, status_code=~"4.."}}[5m])) / clamp_min(sum by (namespace) (rate(http_request_duration_seconds_count{{{NS}}}[5m])), 0.001)', "4xx {{namespace}}"),
    ], 12, y, unit="percent"))
    y += 8

    p.append(row("Business activity", y)); y += 1
    p.append(ts("Orders placed (per 5 minutes)", [(f'sum by (namespace) (increase(orders_placed_total{{{NS}}}[5m]))', "{{namespace}}")], 0, y, h=7))
    p.append(ts("Failed logins (per 5 minutes)", [(f'sum by (namespace) (increase(login_failures_total{{{NS}}}[5m]))', "{{namespace}}")], 12, y, h=7,
                desc="A sudden rise can mean someone is guessing passwords (the API rate-limits logins)"))
    y += 7

    p.append(row("Pods: CPU, memory, availability, scaling", y)); y += 1
    p.append(ts("CPU by pod (cores)", [(f'sum by (pod) (rate(container_cpu_usage_seconds_total{{{NS}, container!="", container!="POD"}}[2m]))', "{{pod}}")],
                0, y, unit="none", desc="From the kubelet (cAdvisor). Compare with the requests and limits in the config repo"))
    p.append(ts("Memory by pod (working set)", [(f'sum by (pod) (container_memory_working_set_bytes{{{NS}, container!="", container!="POD"}})', "{{pod}}")],
                12, y, unit="bytes"))
    y += 8
    p.append(ts("Ready replicas vs desired", [
        (f'sum by (namespace, deployment) (kube_deployment_status_replicas_available{{{NS}}})', "ready {{deployment}} ({{namespace}})"),
        (f'sum by (namespace, deployment) (kube_deployment_spec_replicas{{{NS}}})', "desired {{deployment}} ({{namespace}})"),
    ], 0, y, h=8, desc="Scaling in Git (scenario 4) and the autoscaler (prod) both show up here"))
    p.append(ts("Autoscaler (prod)", [
        ('sum by (horizontalpodautoscaler) (kube_horizontalpodautoscaler_status_current_replicas{namespace="campusbites-prod"})', "current {{horizontalpodautoscaler}}"),
        ('sum by (horizontalpodautoscaler) (kube_horizontalpodautoscaler_spec_max_replicas{namespace="campusbites-prod"})', "max {{horizontalpodautoscaler}}"),
    ], 12, y, h=8))
    y += 8
    p.append(ts("Container restarts (last 30 minutes)", [(f'sum by (pod) (increase(kube_pod_container_status_restarts_total{{{NS}}}[30m]))', "{{pod}}")],
                0, y, h=7, desc="Self-healing by Kubernetes: a crashed container is restarted automatically"))
    p.append(ts("Node.js event loop lag", [(f'max by (pod) (nodejs_eventloop_lag_seconds{{{NS}}})', "{{pod}}")], 12, y, h=7, unit="s"))
    y += 7

    p.append(row("Database (PostgreSQL)", y)); y += 1
    p.append(ts("Open connections", [(f'sum by (namespace) (pg_stat_database_numbackends{{{NS}, datname="campusbites"}})', "{{namespace}}")], 0, y, w=8, h=7))
    p.append(ts("Transactions per second", [
        (f'sum by (namespace) (rate(pg_stat_database_xact_commit{{{NS}, datname="campusbites"}}[2m]))', "commits {{namespace}}"),
        (f'sum by (namespace) (rate(pg_stat_database_xact_rollback{{{NS}, datname="campusbites"}}[2m]))', "rollbacks {{namespace}}"),
    ], 8, y, w=8, h=7))
    p.append(ts("Database size", [(f'max by (namespace) (pg_database_size_bytes{{{NS}, datname="campusbites"}})', "{{namespace}}")], 16, y, w=8, h=7, unit="bytes"))
    return dashboard("campusbites-app", "CampusBites - Application", p,
                     "Health, traffic (rate, errors, latency), business activity, pod resources and database of CampusBites.")


def gitops_dashboard():
    _id[0] = 0
    p = []
    y = 0
    p.append(row("Argo CD: is the cluster equal to Git?", y)); y += 1
    p.append(stat("Applications", 'count(argocd_app_info)', 0, y))
    p.append(stat("Synced", 'count(argocd_app_info{sync_status="Synced"}) or vector(0)', 4, y,
                  thresholds=[{"color": "red", "value": None}, {"color": "green", "value": 1}]))
    p.append(stat("OutOfSync (drift)", 'count(argocd_app_info{sync_status!="Synced"}) or vector(0)', 8, y,
                  thresholds=[{"color": "green", "value": None}, {"color": "orange", "value": 1}],
                  desc="Goes up for a moment during the self-healing demo, then back to 0"))
    p.append(stat("Healthy", 'count(argocd_app_info{health_status="Healthy"}) or vector(0)', 12, y,
                  thresholds=[{"color": "red", "value": None}, {"color": "green", "value": 1}]))
    p.append(stat("Not healthy", 'count(argocd_app_info{health_status!="Healthy"}) or vector(0)', 16, y,
                  thresholds=[{"color": "green", "value": None}, {"color": "red", "value": 1}]))
    p.append(stat("Syncs in the last hour", 'sum(increase(argocd_app_sync_total[1h])) or vector(0)', 20, y, decimals=0))
    y += 4
    p.append(table("Applications", 'argocd_app_info', 0, y, h=7,
                   columns={"name": "Application", "dest_namespace": "Namespace", "sync_status": "Sync", "health_status": "Health"},
                   overrides=[
                       {"matcher": {"id": "byName", "options": "Sync"}, "properties": [
                           {"id": "custom.cellOptions", "value": {"type": "color-background"}},
                           {"id": "mappings", "value": [{"type": "value", "options": {
                               "Synced": {"color": "green", "index": 0}, "OutOfSync": {"color": "orange", "index": 1}}}]}]},
                       {"matcher": {"id": "byName", "options": "Health"}, "properties": [
                           {"id": "custom.cellOptions", "value": {"type": "color-background"}},
                           {"id": "mappings", "value": [{"type": "value", "options": {
                               "Healthy": {"color": "green", "index": 0}, "Progressing": {"color": "blue", "index": 1},
                               "Degraded": {"color": "red", "index": 2}, "Missing": {"color": "orange", "index": 3}}}]}]},
                   ]))
    y += 7
    p.append(ts("Syncs per application (per 10 minutes)", [('sum by (name, phase) (increase(argocd_app_sync_total[10m]))', "{{name}} {{phase}}")], 0, y, h=8,
                desc="Each Git change (CI deploy, scaling, rollback) and each self-heal shows up as a sync"))
    p.append(ts("Out-of-sync applications over time", [('count by (name) (argocd_app_info{sync_status!="Synced"})', "{{name}}")], 12, y, h=8))
    y += 8

    p.append(row("Cluster: node and workloads", y)); y += 1
    p.append(ts("Node CPU used (%)", [('100 * (1 - avg by (instance) (rate(node_cpu_seconds_total{mode="idle"}[2m])))', "{{instance}}")], 0, y, w=8, h=8, unit="percent"))
    p.append(ts("Node memory used (%)", [('100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)', "{{instance}}")], 8, y, w=8, h=8, unit="percent"))
    p.append(ts("Memory by namespace", [('sum by (namespace) (container_memory_working_set_bytes{container!="", container!="POD"})', "{{namespace}}")],
                16, y, w=8, h=8, unit="bytes", stack=True, desc="Shows what monitoring, Argo CD and each environment cost on the server"))
    y += 8
    p.append(ts("Pods not running, by namespace", [('sum by (namespace) (kube_pod_status_phase{phase=~"Pending|Failed|Unknown"})', "{{namespace}}")], 0, y, h=7))
    p.append(ts("Deployments: ready vs desired (all app namespaces)", [
        ('sum by (namespace) (kube_deployment_status_replicas_available{namespace=~"campusbites-.*"})', "ready {{namespace}}"),
        ('sum by (namespace) (kube_deployment_spec_replicas{namespace=~"campusbites-.*"})', "desired {{namespace}}"),
    ], 12, y, h=7))
    return dashboard("campusbites-gitops", "CampusBites - GitOps and Cluster", p,
                     "Argo CD sync and health status of every Application, sync activity, node and namespace resources.",
                     with_namespace=False, refresh="10s")


if __name__ == "__main__":
    out = Path(sys.argv[1])
    out.mkdir(parents=True, exist_ok=True)
    for name, d in (("campusbites-app.json", app_dashboard()), ("campusbites-gitops.json", gitops_dashboard())):
        (out / name).write_text(json.dumps(d, indent=2) + "\n", encoding="utf-8")
        print("wrote", out / name, len(d["panels"]), "panels")
