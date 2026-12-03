# campusbites-config (the GitOps repository)

This repo is the **single source of truth** for what runs on the cluster. Nobody runs `kubectl apply` by hand and
CI never talks to the cluster: Argo CD watches this repo and makes the cluster match it, and puts back anything
that is changed by hand (self-healing).

```
argocd/apps/                      Argo CD objects for the AWS server: 2 projects, dev, prod, monitoring (found by the root app)
argocd/local/                     the same Applications for a local kind cluster (web addresses *.127.0.0.1.sslip.io)
apps/campusbites/base/            everything the app needs: database, exporter, migration job, backup, backend, frontend,
                                  ingress, network policies, resource limits and quota
apps/campusbites/overlays/dev/    dev: 1 backend replica, demo users, smaller requests, image tag written by CI
apps/campusbites/overlays/prod/   prod: 2+ replicas, autoscaling, disruption budget, image tag changed by pull request only
apps/campusbites/ops/             manual jobs (restore drill), never synced by Argo CD
platform/monitoring/              our part of monitoring: dashboards, scrape targets, alert rules, Grafana ingress
scripts/                          smoke test, server health report (doctor), unstick, configure, dashboard generator
scripts/e2e/                      helpers of the end-to-end test workflow
```

## Argo CD applications

| Application | Project | Source | Sync wave |
|---|---|---|---|
| `campusbites-dev` | `campusbites` | `apps/campusbites/overlays/dev` | 0 |
| `campusbites-prod` | `campusbites` | `apps/campusbites/overlays/prod` | 0 |
| `monitoring` | `platform` | kube-prometheus-stack 94.3.1 (Helm) + `platform/monitoring` | 1 |

All three sync automatically with **prune** (delete what was removed from Git) and **self-heal** (undo manual changes).
The projects limit what each application may deploy and where: `campusbites` may only deploy this repo into the two
app namespaces and cannot create cluster-wide objects.

Inside an environment the sync waves give the order: limits, quota, network policies and the database (wave 0),
the migration job (Sync hook, wave 1), backend, frontend, exporter and backup job (2), ingress (3), autoscalers and
disruption budgets (4). Argo CD waits for each wave to be healthy before starting the next one.

## How a release flows

1. A change is merged in the app repo. CI tests, scans and builds the images, pushes them to GHCR with the commit SHA as tag,
   then commits that tag to `overlays/dev/kustomization.yaml`.
2. Argo CD sees the commit and syncs `campusbites-dev` within about 3 minutes (or at once with **Refresh**).
3. To release to prod, run the **Promote dev to prod** workflow of this repo (Actions tab). It checks that the images exist,
   opens a pull request that copies the dev tag into `overlays/prod/kustomization.yaml`, and starts both checks below on it.
   A code owner approves, merging it is the deployment.

## Workflows

| Workflow | What it proves |
|---|---|
| `validate.yml` | Every Kustomize target builds and every object is valid for Kubernetes 1.36, Argo CD and Prometheus CRDs included. Dashboards are valid JSON, no image is untagged. |
| `promote.yml` | Not a check: run by hand. Opens the dev-to-prod pull request (as `github-actions[bot]`, so a code owner can approve it). |
| `gitops-e2e.yml` | A throwaway kind cluster on the GitHub runner installs Argo CD v3.5.9, deploys **this branch** (dev, prod, monitoring), then runs the smoke tests, a self-healing test and the monitoring checks. Nothing touches the AWS server. |

## Rollback

```bash
git revert <commit-that-broke-it> && git push
```

Argo CD deploys the previous version again. The history in Git is also the audit trail.

## What each part is for

| File | Purpose |
|---|---|
| `base/policies.yaml` | Default CPU/memory for any container without limits, and a quota per environment |
| `base/networkpolicy.yaml` | Everything is denied, then: ingress controller to frontend, frontend and Prometheus to backend, backend and jobs to the database, Prometheus to the exporter |
| `base/postgres.yaml` | PostgreSQL 16 as a StatefulSet with a 2 Gi volume, running as a non-root user |
| `base/postgres-exporter.yaml` | Database metrics for Prometheus (`pg_up`, connections, size) |
| `base/migrate-job.yaml` | Runs database migrations and the seed before the new backend starts |
| `base/backup.yaml` | Daily database dump (02:00), kept 7 days on the database volume |
| `ops/restore-drill-job.yaml` | Manual restore drill into a scratch database |
| `overlays/dev/kustomization.yaml` | Dev replica count and `LOG_LEVEL`: change them in Git to demonstrate scaling and configuration changes |
| `overlays/prod/hpa.yaml` | Adds backend and frontend pods automatically when CPU is high |
| `overlays/prod/pdb.yaml` | Keeps at least one pod running during maintenance |
| `platform/monitoring/dashboards/` | Two Grafana dashboards as code (generated by `scripts/generate-dashboards.py`) |
| `platform/monitoring/alerts.yaml` | Alert rules: backend down, database down, restarts, error rate, latency, Argo CD out of sync |
| `platform/monitoring/grafana-admin-secret.yaml` | First sync only: generates the Grafana admin password inside the cluster |

Secrets are **not** in this repo. The app secrets are created in the cluster by the Terraform bootstrap (see the infra repo);
the Grafana password is generated in the cluster.

```bash
# Grafana password (user admin), on the server:
kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d
```

## Server address

The AWS web addresses contain the server IP (`dev.<ip>.sslip.io`). After Terraform creates a server with a new IP:

```bash
./scripts/configure.sh <new-server-ip>
git diff        # check, then commit through a pull request
```

## Check your changes before pushing

```bash
kustomize build apps/campusbites/overlays/dev | kubeconform -strict -summary -
kustomize build platform/monitoring > /dev/null
```

Or open the pull request: both workflows above run on it.
