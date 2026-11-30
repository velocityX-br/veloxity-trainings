#!/usr/bin/env bash
# =============================================================================
# verify.sh — Check the GitOps pipeline end to end (single-cluster local mode).
# Shows the registered cluster, the ApplicationSet, the 3 generated Helm
# Applications, and the podinfo workload in each stage namespace.
# =============================================================================
set -euo pipefail
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

say "Registered cluster(s) in Argo CD"
kubectl -n "${ARGOCD_NAMESPACE}" get secret \
  -l argocd.argoproj.io/secret-type=cluster \
  -L training,stage-dev,stage-staging,stage-prod 2>/dev/null || echo "  (none)"

say "ApplicationSet"
kubectl -n "${ARGOCD_NAMESPACE}" get applicationset podinfo 2>/dev/null || echo "  (not found yet)"

say "Generated Applications (expect podinfo-dev / -staging / -prod)"
kubectl -n "${ARGOCD_NAMESPACE}" get applications \
  -o custom-columns='NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status'

for stage in dev staging prod; do
  say "Workload in namespace podinfo-${stage}"
  kubectl -n "podinfo-${stage}" get deploy \
    -o custom-columns='NAME:.metadata.name,READY:.status.readyReplicas,DESIRED:.spec.replicas' 2>/dev/null \
    || echo "  (not deployed yet)"
done

say "Expected replicas: dev=1, staging=2, prod=3"
