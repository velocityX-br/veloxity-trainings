#!/usr/bin/env bash
# =============================================================================
# verify.sh — Check that the GitOps pipeline is working end to end.
# Prints the ApplicationSet, the 3 generated Applications and their sync/health,
# and the podinfo pods per stage.
# =============================================================================
set -euo pipefail
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

say "ApplicationSet"
kubectl -n "${ARGOCD_NAMESPACE}" get applicationset podinfo 2>/dev/null \
  || echo "  (not found yet — did the root app sync?)"

say "Generated Applications (expect dev / staging / prod)"
kubectl -n "${ARGOCD_NAMESPACE}" get applications \
  -o custom-columns='NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status,REVISION:.spec.source.targetRevision'

for ns in podinfo-dev podinfo-staging podinfo-prod; do
  say "Workload in namespace ${ns}"
  kubectl -n "${ns}" get pods -o wide 2>/dev/null || echo "  (namespace not created yet)"
done

say "Expected replica counts: dev=1, staging=2, prod=3"
