#!/usr/bin/env bash
# port-forward.sh — expose the Argo CD UI on http://localhost:8080
# The server runs in insecure mode (configs.params."server.insecure"=true), so
# it speaks plain HTTP on service port 80 — use http://, not https://.
set -euo pipefail
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
echo "Argo CD UI -> http://localhost:8080  (user: admin)"
echo "Password:   ./scripts/get-password.sh"
echo "Ctrl-C to stop."
kubectl -n "${ARGOCD_NAMESPACE}" port-forward svc/argocd-server 8080:80
