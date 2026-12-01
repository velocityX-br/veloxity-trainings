#!/usr/bin/env bash
# =============================================================================
# install.sh — Stand up the Argo CD GitOps training on a SINGLE kind cluster.
#
# The architecture is multi-tenant + multi-app + multi-cluster capable (see
# docs/multi-cluster.md and scripts/register-clusters.sh MODE=prod). For a laptop
# we run ONE cluster and host every tenant/app/stage in its own namespace. The
# SAME ApplicationSet, AppProjects, and Helm charts are used in both topologies
# — only cluster registration (labels) differs.
#
# Steps:
#   1. Create one kind cluster.
#   2. Install Argo CD (Helm, ApplicationSet controller enabled).
#   3. Register the in-cluster destination with ALL tenant + stage labels + the
#      data-driven Git source annotations (MODE=local).
#   4. Apply the root app-of-apps -> AppProjects + the tenant-apps ApplicationSet
#      -> one Helm Application per discovered tenant/app/stage, each pulling its
#      own values-<stage>.yaml.
#
# Usage:
#   ./install.sh
#   REPO_URL=https://github.com/you/repo.git REVISION=main ./install.sh
# =============================================================================
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-gitops-training}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
ARGOCD_CHART_VERSION="${ARGOCD_CHART_VERSION:-10.20.0}"   # Argo CD v3.6.x

REPO_URL="${REPO_URL:-https://github.com/velocityX-br/veloxity-trainings.git}"
REVISION="${REVISION:-main}"
REPO_BASE_PATH="${REPO_BASE_PATH:-GitOps/}"
export REPO_URL REVISION REPO_BASE_PATH ARGOCD_NAMESPACE

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
CFG="${ROOT_DIR}/cluster-config"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

# ---- 1. kind cluster --------------------------------------------------------
if kind get clusters 2>/dev/null | grep -qx "${CLUSTER_NAME}"; then
  say "kind cluster '${CLUSTER_NAME}' already exists, reusing it"
else
  say "Creating kind cluster '${CLUSTER_NAME}'"
  kind create cluster --config "${CFG}/kind-cluster.yaml"
fi
kubectl cluster-info --context "kind-${CLUSTER_NAME}" >/dev/null

# ---- 2. Argo CD -------------------------------------------------------------
say "Installing Argo CD (chart ${ARGOCD_CHART_VERSION})"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update argo >/dev/null
helm upgrade --install argocd argo/argo-cd \
  --namespace "${ARGOCD_NAMESPACE}" --create-namespace \
  --version "${ARGOCD_CHART_VERSION}" \
  --values "${CFG}/argocd-values.yaml" \
  --wait --timeout 10m

say "Waiting for Argo CD to be ready"
kubectl -n "${ARGOCD_NAMESPACE}" rollout status deploy/argocd-server --timeout=5m
kubectl -n "${ARGOCD_NAMESPACE}" rollout status deploy/argocd-applicationset-controller --timeout=5m

# ---- 3. Register the destination (local mode) -------------------------------
say "Registering in-cluster destination (MODE=local: all three stages)"
MODE=local "${SCRIPT_DIR}/register-clusters.sh"

# ---- 4. Bootstrap root app --------------------------------------------------
say "Applying root app-of-apps"
sed -e "s#REPO_URL#${REPO_URL}#" -e "s#REVISION#${REVISION}#" \
    -e "s#REPO_BASE_PATH#${REPO_BASE_PATH}#" \
  "${ROOT_DIR}/bootstrap/000-root-app.yaml" | kubectl apply -f -

say "Done. Next steps:"
cat <<EOF

  * Watch the ApplicationSet fan out into one Helm app per tenant/app/stage:
      kubectl -n ${ARGOCD_NAMESPACE} get applications -w

  * Verify everything:
      ./scripts/verify.sh

  * Argo CD UI (insecure mode = plain HTTP):
      ./scripts/port-forward.sh        (then http://localhost:8080)
      ./scripts/get-password.sh        (admin password)

  * Open one workload:
      ./scripts/open-app.sh tenant-a podinfo  dev
      ./scripts/open-app.sh tenant-b frontend prod

  Pulling manifests from ${REPO_URL} @ ${REVISION} (base '${REPO_BASE_PATH}')
  For the multi-cluster (production) topology see docs/multi-cluster.md.
EOF
