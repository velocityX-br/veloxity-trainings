#!/usr/bin/env bash
# port-forward.sh — expose the Argo CD UI on http://localhost:8080
# Server runs in insecure mode (plain HTTP on service port 80) — use http://.
set -euo pipefail
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
MGMT_CONTEXT="${MGMT_CONTEXT:-kind-gitops-mgmt}"
echo "Argo CD UI -> http://localhost:8080  (user: admin)"
echo "Password:   ./scripts/get-password.sh"
echo "Ctrl-C to stop."
kubectl --context "${MGMT_CONTEXT}" -n "${ARGOCD_NAMESPACE}" port-forward svc/argocd-server 8080:80
