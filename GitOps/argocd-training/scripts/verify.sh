#!/usr/bin/env bash
# =============================================================================
# verify.sh — Check the multi-app / multi-env GitOps pipeline end to end
# (local mode). Shows the registered cluster, the ApplicationSet, the
# AppProjects (one per environment), the generated Applications (one per
# app/stage), and each workload in its <stage>-<app> namespace.
# =============================================================================
set -euo pipefail
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

say "Registered cluster(s) in Argo CD"
kubectl -n "${ARGOCD_NAMESPACE}" get secret \
  -l argocd.argoproj.io/secret-type=cluster \
  -L training,stage-dev,stage-staging,stage-prod 2>/dev/null || echo "  (none)"

say "AppProjects (environment isolation boundaries)"
kubectl -n "${ARGOCD_NAMESPACE}" get appproject dev staging prod 2>/dev/null || echo "  (not found yet)"

say "ApplicationSet"
kubectl -n "${ARGOCD_NAMESPACE}" get applicationset tenant-apps 2>/dev/null || echo "  (not found yet)"

say "Generated Applications (per app/stage)"
kubectl -n "${ARGOCD_NAMESPACE}" get applications \
  -o custom-columns='NAME:.metadata.name,PROJECT:.spec.project,SYNC:.status.sync.status,HEALTH:.status.health.status'

# Expected units (local mode): podinfo in dev,staging,prod and
# frontend in dev,staging,prod. Namespace convention is <stage>-<app>.
for unit in "podinfo dev" "podinfo staging" "podinfo prod" \
            "frontend dev" "frontend staging" "frontend prod"; do
  set -- $unit
  ns="$2-$1"
  say "Workload in namespace ${ns}"
  kubectl -n "${ns}" get deploy \
    -o custom-columns='NAME:.metadata.name,READY:.status.readyReplicas,DESIRED:.spec.replicas' 2>/dev/null \
    || echo "  (not deployed yet)"
done

say "Expected replicas: dev=1, staging=2, prod=3 (per component)"
echo "Note: each environment (dev/staging/prod) is its own AppProject."
