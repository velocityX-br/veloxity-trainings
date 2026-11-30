#!/usr/bin/env bash
# port-forward.sh — expose the Argo CD UI on https://localhost:8443
set -euo pipefail
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
echo "Argo CD UI -> https://localhost:8443  (user: admin)"
echo "Password:   ./scripts/get-password.sh"
echo "Ctrl-C to stop."
kubectl -n "${ARGOCD_NAMESPACE}" port-forward svc/argocd-server 8443:443
