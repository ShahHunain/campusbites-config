# campusbites-config (the GitOps repository)

This repo is the **single source of truth** for what runs on the cluster. Nobody runs `kubectl apply` by hand:
Argo CD watches this repo and makes the cluster match it.

```
argocd/apps/                      one Argo CD "Application" per environment (picked up by the root app)
apps/campusbites/base/            everything the app needs: database, migration job, backend, frontend, ingress, network policies
apps/campusbites/overlays/dev/    dev settings: 1 replica, demo users, image tags updated automatically by CI
apps/campusbites/overlays/prod/   prod settings: 2 replicas, autoscaling, disruption budget, image tags changed by pull request only
```

## One-time setup

```bash
./scripts/configure.sh <server-public-ip>
git add -A && git commit -m "Configure server address" && git push
```

## How a release flows

1. A change is merged in the app repo. CI builds and scans the images, then commits the new image tag to `overlays/dev/kustomization.yaml`.
2. Argo CD sees the commit and syncs `campusbites-dev`: database first, then the migration job, then the backend and frontend, then the ingress.
3. To release to prod, open a pull request that copies the same tags into `overlays/prod/kustomization.yaml`. Merging it is the deployment.

## Rollback

```bash
git revert <commit-that-broke-it> && git push
```

Argo CD deploys the previous version again. The history in Git is also the audit trail.

## What each part is for

| File | Purpose |
|---|---|
| `networkpolicy.yaml` | Only the ingress controller can reach the frontend, only the frontend can reach the backend, only the backend can reach the database |
| `migrate-job.yaml` | Runs database migrations before the new backend starts (Argo CD sync wave 1) |
| `backup.yaml` | Daily database dump (02:00), kept 7 days on the database volume |
| `ops/restore-drill-job.yaml` | Manual restore drill into a scratch database (not synced by Argo CD) |
| `overlays/dev/kustomization.yaml` | Dev replica count and `LOG_LEVEL`: change them in Git to demonstrate scaling and configuration changes |
| `overlays/prod/hpa.yaml` | Adds backend pods automatically when CPU is high |
| `overlays/prod/pdb.yaml` | Keeps at least one pod running during maintenance |

Secrets are **not** in this repo. They are created in the cluster by the Terraform bootstrap (see the infra repo).

## Check your changes before pushing

```bash
kustomize build apps/campusbites/overlays/dev | kubeconform -strict -summary -
```
