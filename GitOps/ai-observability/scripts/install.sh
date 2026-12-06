#!/usr/bin/env bash
# =============================================================================
# install.sh — bootstrap the ai-observability module onto an existing Argo CD
# training cluster. Everything except this root app is declarative and Git-
# managed; this script only applies the root app-of-apps and waits for the
# stack to converge.
#
# WHAT IS DECLARATIVE (restored automatically, no script needed):
#   - ai-observability AppProject ............... Argo CD AppProject
#   - ai-observability-dev Application .......... Argo CD Application
#   - Jaeger / OTel Collector / Prometheus ...... chart under ../chart
#
# PREREQUISITE: the argocd-training module is installed (kind cluster + Argo
# CD). If not:  cd ../argocd-training && ./scripts/install.sh
#
# Usage:
#   ./install.sh
#   REPO_URL=https://github.com/you/repo.git REVISION=main ./install.sh
#
# NOTE ON REVISION: the root app's definitions are read from REVISION (default
# main), and the child Application's chart source is pinned to main in
# bootstrap/applications/apps.yaml. Monitoring is infrastructure: it follows
# the stable branch, decoupled from whatever branch the tenant appset
# experiment is currently tracking.
# =============================================================================
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-gitops-training}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
APP_NAMESPACE="${APP_NAMESPACE:-dev-ai-observability}"

REPO_URL="${REPO_URL:-https://github.com/velocityX-br/veloxity-trainings.git}"
REVISION="${REVISION:-main}"
REPO_BASE_PATH="${REPO_BASE_PATH:-GitOps/}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

# ---- 0. Sanity: the Argo CD training cluster must exist ---------------------
if ! kubectl --context "kind-${CLUSTER_NAME}" get ns "${ARGOCD_NAMESPACE}" >/dev/null 2>&1; then
  echo "ERROR: namespace '${ARGOCD_NAMESPACE}' not found on kind-${CLUSTER_NAME}."
  echo "       Install the base module first:  cd ../argocd-training && ./scripts/install.sh"
  exit 1
fi
kubectl config use-context "kind-${CLUSTER_NAME}" >/dev/null

# ---- 1. Apply the root app-of-apps (everything flows from Git) --------------
say "Applying root app-of-apps (AppProject + ai-observability-dev Application)"
sed -e "s#REPO_URL#${REPO_URL}#" -e "s#REVISION#${REVISION}#" \
    -e "s#REPO_BASE_PATH#${REPO_BASE_PATH}#" \
  "${ROOT_DIR}/bootstrap/000-root-app.yaml" | kubectl apply -f -

# ---- 2. Wait for the stack to converge --------------------------------------
say "Waiting for ai-observability-dev to sync (first image pulls can take a minute)"
for i in $(seq 1 60); do
  STATUS="$(kubectl -n "${ARGOCD_NAMESPACE}" get application ai-observability-dev \
    --no-headers 2>/dev/null | awk '{print $2, $3}' || true)"
  echo "  [${i}] ${STATUS:-waiting for Application to appear...}"
  [ "${STATUS}" = "Synced Healthy" ] && break
  sleep 10
done

if [ "${STATUS:-}" != "Synced Healthy" ]; then
  echo "  (not Synced/Healthy yet — check: kubectl -n ${ARGOCD_NAMESPACE} get application ai-observability-dev)"
else
  kubectl -n "${APP_NAMESPACE}" get pods 2>/dev/null | sed 's/^/  /'
fi

# ---- 3. Next steps ----------------------------------------------------------
say "Done. Next steps:"
cat <<EOF

  * Expose the endpoints:   ./scripts/port-forward.sh
  * Verify the stack:       ./scripts/verify.sh
  * Send a smoke trace and open it in Jaeger:
      OTEL_TRACES_EXPORTER=otlp OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf \\
      OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318 <your app>

  Pulling manifests from ${REPO_URL} @ ${REVISION} (base '${REPO_BASE_PATH}')
EOF
