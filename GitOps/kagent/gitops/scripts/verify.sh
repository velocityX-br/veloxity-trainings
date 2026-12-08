#!/usr/bin/env bash
# =============================================================================
# verify.sh — read-only health check for the GitOps-managed kagent stack.
# =============================================================================
set -euo pipefail

TARGET_CONTEXT="${TARGET_CONTEXT:-kind-kagent}"
ARGOCD_CONTEXT="${ARGOCD_CONTEXT:-kind-gitops-training}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
KAGENT_NAMESPACE="${KAGENT_NAMESPACE:-kagent}"
TARGET_KUBECONFIG="${TARGET_KUBECONFIG:-}"
ARGOCD_KUBECONFIG="${ARGOCD_KUBECONFIG:-}"

if [ -z "${TARGET_KUBECONFIG}" ] && [ -f /tmp/kubeconfig-kagent ]; then
  TARGET_KUBECONFIG=/tmp/kubeconfig-kagent
fi
if [ -z "${ARGOCD_KUBECONFIG}" ] && [ -f /tmp/kubeconfig-gitops ]; then
  ARGOCD_KUBECONFIG=/tmp/kubeconfig-gitops
fi

TARGET_KUBECTL=(kubectl)
ARGOCD_KUBECTL=(kubectl)
[ -n "${TARGET_KUBECONFIG}" ] && TARGET_KUBECTL+=(--kubeconfig "${TARGET_KUBECONFIG}")
[ -n "${ARGOCD_KUBECONFIG}" ] && ARGOCD_KUBECTL+=(--kubeconfig "${ARGOCD_KUBECONFIG}")
TARGET_KUBECTL+=(--context "${TARGET_CONTEXT}")
ARGOCD_KUBECTL+=(--context "${ARGOCD_CONTEXT}")

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

say "Argo CD Applications"
for app in kagent-root kagent-crds kagent; do
  STATUS="$("${ARGOCD_KUBECTL[@]}" -n "${ARGOCD_NAMESPACE}" get application "${app}" \
    -o jsonpath='{.status.sync.status}{" "}{.status.health.status}' 2>/dev/null || true)"
  printf '  %-14s %s\n' "${app}" "${STATUS:-missing}"
  [ "${STATUS}" = "Synced Healthy" ] || fail "${app} is not Synced/Healthy"
done

say "Deployments"
for deploy in kagent-controller kagent-ui kagent-tools; do
  "${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" get deployment "${deploy}" >/dev/null 2>&1 \
    || fail "deployment/${deploy} is missing"
  "${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" rollout status "deployment/${deploy}" --timeout=30s >/dev/null \
    || fail "deployment/${deploy} is not ready"
  printf '  deployment/%-20s ready\n' "${deploy}"
done

say "Custom resources"
CRD_LIST="$("${TARGET_KUBECTL[@]}" get crd -o name)"
[[ "${CRD_LIST}" == *"agents.api.kagent.dev"* ]] || fail "kagent Agent CRD is missing"
"${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" get modelconfig default-model-config >/dev/null \
  || fail "default-model-config is missing"
"${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" get workerpool kagent-default >/dev/null \
  || fail "WorkerPool/kagent-default is missing"
for harness in kagent-default codex-default claude-default; do
  "${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" get harness "${harness}" >/dev/null \
    || fail "Harness/${harness} is missing"
  printf '  harness/%-22s present\n' "${harness}"
done

say "Secrets (names only; values are never read)"
for secret in kagent-openai kagent-postgres-owner kagent-postgres-readwrite; do
  "${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" get secret "${secret}" >/dev/null \
    || fail "Secret/${secret} is missing"
  printf '  secret/%-26s present\n' "${secret}"
done

say "Pods"
"${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" get pods

printf '\nAll kagent GitOps checks passed.\n'
