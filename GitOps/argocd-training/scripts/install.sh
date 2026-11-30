#!/usr/bin/env bash
# =============================================================================
# install.sh — Stand up the MULTI-CLUSTER Argo CD GitOps training environment.
#
# Topology (4 kind clusters):
#   gitops-mgmt     -> Argo CD (control plane only, no workloads)
#   gitops-dev      -> podinfo (dev)      stage=dev
#   gitops-staging  -> podinfo (staging)  stage=staging
#   gitops-prod     -> podinfo (prod)     stage=prod
#
# Steps:
#   1. Create the 4 kind clusters.
#   2. Install Argo CD on the management cluster (Helm, ApplicationSet enabled).
#   3. Register dev/staging/prod as remote clusters, each labelled with its
#      stage and annotated with the data-driven Git source.
#   4. Apply the root app-of-apps -> ApplicationSet -> one Helm Application per
#      cluster, each pulling its own values-<stage>.yaml.
#
# Usage:
#   ./install.sh
#   REPO_URL=https://github.com/you/repo.git REVISION=main ./install.sh
# =============================================================================
set -euo pipefail

ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
ARGOCD_CHART_VERSION="${ARGOCD_CHART_VERSION:-10.20.0}"   # Argo CD v3.6.x
MGMT_CONTEXT="kind-gitops-mgmt"

REPO_URL="${REPO_URL:-https://github.com/velocityX-br/veloxity-trainings.git}"
REVISION="${REVISION:-main}"
REPO_BASE_PATH="${REPO_BASE_PATH:-GitOps/}"
export REPO_URL REVISION REPO_BASE_PATH ARGOCD_NAMESPACE MGMT_CONTEXT

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
CFG="${ROOT_DIR}/cluster-config"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

# ---- 1. kind clusters -------------------------------------------------------
create_cluster() {
  local name="$1" cfg="$2"
  if kind get clusters 2>/dev/null | grep -qx "${name}"; then
    say "kind cluster '${name}' already exists, reusing it"
  else
    say "Creating kind cluster '${name}'"
    kind create cluster --config "${cfg}"
  fi
}
create_cluster gitops-mgmt    "${CFG}/kind-mgmt.yaml"
create_cluster gitops-dev     "${CFG}/kind-dev.yaml"
create_cluster gitops-staging "${CFG}/kind-staging.yaml"
create_cluster gitops-prod    "${CFG}/kind-prod.yaml"

# ---- 2. Argo CD on the management cluster -----------------------------------
say "Installing Argo CD on ${MGMT_CONTEXT} (chart ${ARGOCD_CHART_VERSION})"
helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
helm repo update argo >/dev/null
helm --kube-context "${MGMT_CONTEXT}" upgrade --install argocd argo/argo-cd \
  --namespace "${ARGOCD_NAMESPACE}" --create-namespace \
  --version "${ARGOCD_CHART_VERSION}" \
  --values "${CFG}/argocd-values.yaml" \
  --wait --timeout 10m

kubectl --context "${MGMT_CONTEXT}" -n "${ARGOCD_NAMESPACE}" rollout status deploy/argocd-server --timeout=5m
kubectl --context "${MGMT_CONTEXT}" -n "${ARGOCD_NAMESPACE}" rollout status deploy/argocd-applicationset-controller --timeout=5m

# ---- 3. Register the workload clusters --------------------------------------
say "Registering dev/staging/prod as remote clusters"
"${SCRIPT_DIR}/register-remote-clusters.sh"

# ---- 4. Bootstrap root app --------------------------------------------------
say "Applying root app-of-apps"
sed -e "s#REPO_URL#${REPO_URL}#" -e "s#REVISION#${REVISION}#" \
    -e "s#REPO_BASE_PATH#${REPO_BASE_PATH}#" \
  "${ROOT_DIR}/bootstrap/000-root-app.yaml" | kubectl --context "${MGMT_CONTEXT}" apply -f -

say "Done. Next steps:"
cat <<EOF

  * Watch the ApplicationSet fan out (one Helm app per cluster):
      kubectl --context ${MGMT_CONTEXT} -n ${ARGOCD_NAMESPACE} get applications -w

  * Verify everything:
      ./scripts/verify.sh

  * Open the Argo CD UI (insecure mode = plain HTTP):
      ./scripts/port-forward.sh        (then http://localhost:8080)

  * Admin password:
      ./scripts/get-password.sh

  * Open one podinfo stage (switches kube-context for you):
      ./scripts/open-app.sh dev|staging|prod

  Pulling manifests from ${REPO_URL} @ ${REVISION} (base '${REPO_BASE_PATH}')
EOF
