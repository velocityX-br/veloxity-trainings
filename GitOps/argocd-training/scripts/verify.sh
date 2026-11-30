#!/usr/bin/env bash
# =============================================================================
# verify.sh — Check the multi-cluster GitOps pipeline end to end.
# Shows the ApplicationSet, the generated Applications (one per cluster), and
# the podinfo workload on EACH workload cluster.
# =============================================================================
set -euo pipefail
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
MGMT_CONTEXT="${MGMT_CONTEXT:-kind-gitops-mgmt}"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

say "Registered clusters in Argo CD"
kubectl --context "${MGMT_CONTEXT}" -n "${ARGOCD_NAMESPACE}" get secret \
  -l argocd.argoproj.io/secret-type=cluster -L stage,training 2>/dev/null \
  || echo "  (none)"

say "ApplicationSet"
kubectl --context "${MGMT_CONTEXT}" -n "${ARGOCD_NAMESPACE}" get applicationset podinfo 2>/dev/null \
  || echo "  (not found yet)"

say "Generated Applications (expect podinfo-dev / -staging / -prod)"
kubectl --context "${MGMT_CONTEXT}" -n "${ARGOCD_NAMESPACE}" get applications \
  -o custom-columns='NAME:.metadata.name,DEST:.spec.destination.server,SYNC:.status.sync.status,HEALTH:.status.health.status'

for stage in dev staging prod; do
  say "Workload on cluster gitops-${stage} (namespace podinfo-${stage})"
  kubectl --context "kind-gitops-${stage}" -n "podinfo-${stage}" \
    get deploy -o custom-columns='NAME:.metadata.name,READY:.status.readyReplicas,DESIRED:.spec.replicas' 2>/dev/null \
    || echo "  (not deployed yet)"
done

say "Expected replicas: dev=1, staging=2, prod=3 — each on its OWN cluster"
