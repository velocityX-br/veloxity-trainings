#!/usr/bin/env bash
# =============================================================================
# verify.sh — Check the multi-tenant GitOps pipeline end to end (local mode).
# Shows the registered cluster, the ApplicationSet, the AppProjects, the
# generated Applications (one per tenant/app/stage), and each workload in its
# <tenant>-<app>-<stage> namespace.
# =============================================================================
set -euo pipefail
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

say "Registered cluster(s) in Argo CD"
kubectl -n "${ARGOCD_NAMESPACE}" get secret \
  -l argocd.argoproj.io/secret-type=cluster \
  -L training,tenant-tenant-a,tenant-tenant-b,stage-dev,stage-staging,stage-prod 2>/dev/null || echo "  (none)"

say "AppProjects (tenant isolation boundaries)"
kubectl -n "${ARGOCD_NAMESPACE}" get appproject tenant-a tenant-b 2>/dev/null || echo "  (not found yet)"

say "ApplicationSet"
kubectl -n "${ARGOCD_NAMESPACE}" get applicationset tenant-apps 2>/dev/null || echo "  (not found yet)"

say "Generated Applications (per tenant/app/stage)"
kubectl -n "${ARGOCD_NAMESPACE}" get applications \
  -o custom-columns='NAME:.metadata.name,PROJECT:.spec.project,SYNC:.status.sync.status,HEALTH:.status.health.status'

# Expected units (local mode): tenant-a/podinfo in dev,staging,prod and
# tenant-b/frontend in dev,prod (frontend has no staging on purpose).
for unit in "tenant-a podinfo dev" "tenant-a podinfo staging" "tenant-a podinfo prod" \
            "tenant-b frontend dev" "tenant-b frontend prod"; do
  set -- $unit
  ns="$1-$2-$3"
  say "Workload in namespace ${ns}"
  kubectl -n "${ns}" get deploy \
    -o custom-columns='NAME:.metadata.name,READY:.status.readyReplicas,DESIRED:.spec.replicas' 2>/dev/null \
    || echo "  (not deployed yet)"
done

say "Expected replicas: podinfo dev=1/staging=2/prod=3, frontend dev=1/prod=3"
echo "Note: tenant-b/frontend has NO staging — per-app, per-stage opt-in."
