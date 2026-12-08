#!/usr/bin/env bash
# =============================================================================
# port-forward.sh — open the kagent UI without adding an Ingress.
#
# Usage:
#   ./port-forward.sh                 # http://127.0.0.1:18080
#   LOCAL_PORT=8081 ./port-forward.sh
# =============================================================================
set -euo pipefail

TARGET_CONTEXT="${TARGET_CONTEXT:-kind-kagent}"
TARGET_KUBECONFIG="${TARGET_KUBECONFIG:-}"
KAGENT_NAMESPACE="${KAGENT_NAMESPACE:-kagent}"
LOCAL_PORT="${LOCAL_PORT:-18080}"

if [ -z "${TARGET_KUBECONFIG}" ] && [ -f /tmp/kubeconfig-kagent ]; then
  TARGET_KUBECONFIG=/tmp/kubeconfig-kagent
fi

KUBECTL=(kubectl)
[ -n "${TARGET_KUBECONFIG}" ] && KUBECTL+=(--kubeconfig "${TARGET_KUBECONFIG}")
KUBECTL+=(--context "${TARGET_CONTEXT}")

printf 'kagent UI: http://127.0.0.1:%s  (Ctrl-C to stop)\n' "${LOCAL_PORT}"
exec "${KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" port-forward service/kagent-ui "${LOCAL_PORT}:8080"
