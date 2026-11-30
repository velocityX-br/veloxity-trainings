#!/usr/bin/env bash
# =============================================================================
# install.sh — Stand up the full Argo CD GitOps training environment.
#
# Steps:
#   1. Create a local kind cluster (3 nodes).
#   2. Install Argo CD via Helm (ApplicationSet controller enabled).
#   3. Register this repository as the data source on the in-cluster
#      destination (annotations git_url / revision), then label it so the
#      matrix ApplicationSet selects it.
#   4. Apply the root app-of-apps, which pulls in the ApplicationSet from Git.
#
# After this, Git is the source of truth. Edit the overlays, push, and watch
# Argo CD reconcile.
#
# Usage:
#   ./install.sh                              # uses defaults below
#   REPO_URL=https://github.com/you/repo.git REVISION=main ./install.sh
# =============================================================================
set -euo pipefail

# ---- Config (override via environment) --------------------------------------
CLUSTER_NAME="${CLUSTER_NAME:-gitops-training}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
ARGOCD_CHART_VERSION="${ARGOCD_CHART_VERSION:-10.20.0}"   # argo-cd Helm chart (Argo CD v3.6.x)

# The Git repo and revision the ApplicationSet will pull manifests from.
# REPLACE with your own fork/clone URL. The data-driven design means you only
# change it HERE (an annotation on the cluster), never in the ApplicationSet.
REPO_URL="${REPO_URL:-https://github.com/velocityX-br/veloxity-trainings.git}"
REVISION="${REVISION:-main}"
# Directory prefix inside the repo where argocd-training/ lives (trailing slash,
# or empty if it is at the repo root). In this repo the tree is under GitOps/.
REPO_BASE_PATH="${REPO_BASE_PATH:-GitOps/}"
export REPO_URL REVISION REPO_BASE_PATH

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

# ---- 1. kind cluster --------------------------------------------------------
if kind get clusters 2>/dev/null | grep -qx "${CLUSTER_NAME}"; then
  say "kind cluster '${CLUSTER_NAME}' already exists, reusing it"
else
  say "Creating kind cluster '${CLUSTER_NAME}'"
  kind create cluster --config "${ROOT_DIR}/cluster-config/kind-cluster.yaml"
fi
kubectl cluster-info --context "kind-${CLUSTER_NAME}" >/dev/null

# ---- 2. Argo CD -------------------------------------------------------------
say "Installing Argo CD (chart ${ARGOCD_CHART_VERSION})"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update argo >/dev/null
helm upgrade --install argocd argo/argo-cd \
  --namespace "${ARGOCD_NAMESPACE}" --create-namespace \
  --version "${ARGOCD_CHART_VERSION}" \
  --values "${ROOT_DIR}/cluster-config/argocd-values.yaml" \
  --wait --timeout 10m

say "Waiting for Argo CD components to be ready"
kubectl -n "${ARGOCD_NAMESPACE}" rollout status deploy/argocd-server --timeout=5m
kubectl -n "${ARGOCD_NAMESPACE}" rollout status deploy/argocd-applicationset-controller --timeout=5m

# ---- 3. Data-driven registration of the destination cluster -----------------
# Argo CD represents the in-cluster destination with a Secret named
# "in-cluster" (we create/patch it). The matrix ApplicationSet reads git_url /
# revision from its annotations and selects it via the `training=true` label —
# exactly the mechanism used in the source GitOps repo.
say "Registering in-cluster destination with repo metadata"
"${SCRIPT_DIR}/register-cluster.sh"

# ---- 4. Bootstrap root app --------------------------------------------------
say "Applying root app-of-apps"
sed -e "s#REPO_URL#${REPO_URL}#" -e "s#REVISION#${REVISION}#" \
    -e "s#REPO_BASE_PATH#${REPO_BASE_PATH}#" \
  "${ROOT_DIR}/bootstrap/000-root-app.yaml" | kubectl apply -f -

say "Done. Next steps:"
cat <<EOF

  * Watch the ApplicationSet generate 3 Applications:
      kubectl -n ${ARGOCD_NAMESPACE} get applications -w

  * Open the Argo CD UI (insecure mode = plain HTTP):
      ./scripts/port-forward.sh        (then http://localhost:8080)

  * Get the admin password:
      ./scripts/get-password.sh

  NOTE: Pulling manifests from
      ${REPO_URL} @ ${REVISION} (base path '${REPO_BASE_PATH}')
  To use a fork, re-run with:
      REPO_URL=<git-url> REVISION=<branch> REPO_BASE_PATH=<prefix/> ./scripts/install.sh
EOF
