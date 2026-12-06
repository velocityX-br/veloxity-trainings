#!/usr/bin/env bash
# =============================================================================
# teardown.sh — remove the ai-observability module, leaving the base
# argocd-training cluster and every other app untouched.
#
# Deleting the root app prunes the child Applications and, through their
# finalizers, the Jaeger / OTel Collector / Prometheus workloads.
#
# NOTE: the dev-ai-observability NAMESPACE is not deleted — Argo CD created it
# via the CreateNamespace sync option, which creates but never tracks or prunes
# namespaces. Delete it by hand if you want a fully clean slate (any pull
# secrets you created in it go with it).
# =============================================================================
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-gitops-training}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
APP_NAMESPACE="${APP_NAMESPACE:-dev-ai-observability}"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

say "Deleting the root app-of-apps (prunes AppProject + child app + workloads)"
kubectl --context "kind-${CLUSTER_NAME}" -n "${ARGOCD_NAMESPACE}" \
  delete application ai-observability-root-app --ignore-not-found

# Belt and braces in case cascade deletion is still in flight.
kubectl --context "kind-${CLUSTER_NAME}" -n "${ARGOCD_NAMESPACE}" \
  delete application -l app=ai-observability --ignore-not-found
kubectl --context "kind-${CLUSTER_NAME}" -n "${ARGOCD_NAMESPACE}" \
  delete appproject ai-observability --ignore-not-found

say "Leftover namespace ${APP_NAMESPACE} (kept on purpose — see header note)"
kubectl --context "kind-${CLUSTER_NAME}" get ns "${APP_NAMESPACE}" >/dev/null 2>&1 \
  && echo "  kubectl delete ns ${APP_NAMESPACE}   # if you really want it gone" \
  || echo "  (already gone)"

say "Done. The base cluster, tenant apps and the oauth2-proxy module are untouched."
