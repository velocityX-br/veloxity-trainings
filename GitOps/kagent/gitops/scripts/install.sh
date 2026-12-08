#!/usr/bin/env bash
# =============================================================================
# install.sh — bootstrap kagent GitOps onto the training clusters.
#
# Prerequisites:
#   - The gitops-training kind cluster runs Argo CD (argocd-training module).
#   - The kagent kind cluster runs Substrate and PostgreSQL.
#   - This GitOps repository has been pushed to the URL used below.
#
# Steps:
#   1. Register the kagent cluster with Argo CD as `kagent-dev`.
#   2. Adopt resources from the old imperative Helm install, if present.
#   3. Apply the kagent-root app-of-apps. Argo CD creates the AppProject and
#      the kagent-crds / kagent Applications and keeps them reconciled.
#   4. Wait for both Applications to become Synced/Healthy.
#
# Usage:
#   TARGET_KUBECONFIG=/tmp/kubeconfig-kagent \
#   ARGOCD_KUBECONFIG=/tmp/kubeconfig-gitops \
#     ./install.sh
#
#   REPO_URL=https://github.com/you/veloxity-trainings.git REVISION=main \
#     ./install.sh
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GITOPS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

ARGOCD_CONTEXT="${ARGOCD_CONTEXT:-kind-gitops-training}"
TARGET_CONTEXT="${TARGET_CONTEXT:-kind-kagent}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
KAGENT_NAMESPACE="${KAGENT_NAMESPACE:-kagent}"
ARGOCD_KUBECONFIG="${ARGOCD_KUBECONFIG:-}"
TARGET_KUBECONFIG="${TARGET_KUBECONFIG:-}"

REPO_URL="${REPO_URL:-https://github.com/velocityX-br/veloxity-trainings.git}"
REVISION="${REVISION:-main}"
REPO_BASE_PATH="${REPO_BASE_PATH:-GitOps}"

for cmd in kubectl sed; do
  command -v "$cmd" >/dev/null 2>&1 || {
    echo "ERROR: required command '$cmd' is not installed" >&2
    exit 1
  }
done

if [ -z "${TARGET_KUBECONFIG}" ] && [ -f /tmp/kubeconfig-kagent ]; then
  TARGET_KUBECONFIG=/tmp/kubeconfig-kagent
fi
if [ -z "${ARGOCD_KUBECONFIG}" ] && [ -f /tmp/kubeconfig-gitops ]; then
  ARGOCD_KUBECONFIG=/tmp/kubeconfig-gitops
fi

ARGOCD_KUBECTL=(kubectl)
TARGET_KUBECTL=(kubectl)
[ -n "${ARGOCD_KUBECONFIG}" ] && ARGOCD_KUBECTL+=(--kubeconfig "${ARGOCD_KUBECONFIG}")
[ -n "${TARGET_KUBECONFIG}" ] && TARGET_KUBECTL+=(--kubeconfig "${TARGET_KUBECONFIG}")
ARGOCD_KUBECTL+=(--context "${ARGOCD_CONTEXT}")
TARGET_KUBECTL+=(--context "${TARGET_CONTEXT}")

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

wait_for_app() {
  local app="$1"
  local status=""
  for i in $(seq 1 90); do
    status="$("${ARGOCD_KUBECTL[@]}" -n "${ARGOCD_NAMESPACE}" get application "${app}" \
      -o jsonpath='{.status.sync.status}{" "}{.status.health.status}' 2>/dev/null || true)"
    printf '  [%02d/90] %-14s %s\n' "${i}" "${app}" "${status:-waiting for Application}"
    [ "${status}" = "Synced Healthy" ] && return 0
    sleep 10
  done
  echo "ERROR: ${app} did not become Synced/Healthy" >&2
  return 1
}

"${ARGOCD_KUBECTL[@]}" -n "${ARGOCD_NAMESPACE}" get deploy argocd-server >/dev/null
"${TARGET_KUBECTL[@]}" get --raw=/readyz >/dev/null

# Ensure the generated artifacts exist. They are committed; this is a guard for
# a fresh clone where generation was accidentally skipped.
if [ ! -f "${GITOPS_DIR}/../helm/kagent/Chart.yaml" ] || \
   [ ! -f "${GITOPS_DIR}/../helm/kagent/Chart.lock" ] || \
   [ ! -d "${GITOPS_DIR}/../helm/kagent/charts" ]; then
  say "Generated chart artifacts are missing; running package-charts.sh"
  "${SCRIPT_DIR}/package-charts.sh"
fi

say "Registering the destination cluster"
TARGET_KUBECONFIG="${TARGET_KUBECONFIG}" \
ARGOCD_KUBECONFIG="${ARGOCD_KUBECONFIG}" \
TARGET_CONTEXT="${TARGET_CONTEXT}" \
ARGOCD_CONTEXT="${ARGOCD_CONTEXT}" \
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE}" \
  "${SCRIPT_DIR}/register-cluster.sh"

if [ "${SKIP_LEGACY_MIGRATION:-false}" != "true" ]; then
  say "Checking for the legacy imperative Helm installation"
  TARGET_KUBECONFIG="${TARGET_KUBECONFIG}" \
  TARGET_CONTEXT="${TARGET_CONTEXT}" \
  KAGENT_NAMESPACE="${KAGENT_NAMESPACE}" \
    "${SCRIPT_DIR}/migrate-from-helm.sh"
fi

say "Applying root app-of-apps (${REPO_URL} @ ${REVISION})"
sed \
  -e "s#REPO_URL#${REPO_URL}#g" \
  -e "s#REVISION#${REVISION}#g" \
  -e "s#REPO_BASE_PATH#${REPO_BASE_PATH}#g" \
  "${GITOPS_DIR}/bootstrap/000-root-app.yaml" \
  | "${ARGOCD_KUBECTL[@]}" apply -f -

wait_for_app kagent-root
wait_for_app kagent-crds
wait_for_app kagent

say "kagent Applications are Synced/Healthy"
"${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" get pods

cat <<EOF

Next steps:
  * Verify CRDs, Harnesses and the WorkerPool:
      ${SCRIPT_DIR}/verify.sh
  * Open the kagent UI:
      ${SCRIPT_DIR}/port-forward.sh
  * Pull a future upstream source update:
      ${SCRIPT_DIR}/sync-upstream.sh

GitOps source: ${REPO_URL} @ ${REVISION} (${REPO_BASE_PATH}/kagent)
Argo CD:       ${ARGOCD_CONTEXT} / ${ARGOCD_NAMESPACE}
Workload:      ${TARGET_CONTEXT} / ${KAGENT_NAMESPACE}
EOF
