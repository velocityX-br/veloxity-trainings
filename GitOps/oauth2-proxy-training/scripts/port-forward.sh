#!/usr/bin/env bash
# =============================================================================
# port-forward.sh — expose the endpoints the auth flows need.
#
# Usage:
#   ./port-forward.sh            # native-OIDC mode (argocd-server + Keycloak)
#   ./port-forward.sh --edge     # edge-auth mode (oauth2-proxy + Keycloak)
#
# Endpoints:
#   :8180  keycloak      — the identity provider. The browser is redirected here
#                          to log in, so it must be reachable on the SAME host
#                          the tokens are issued for:
#                          http://keycloak.training.local:8180
#                          >>> Add this line to /etc/hosts (once):
#                                127.0.0.1 keycloak.training.local
#   :4180  oauth2-proxy  — (edge mode) the ONLY Argo CD entrypoint. Browsing here
#                          triggers Keycloak login, then proxies to argocd-server.
#   :8081  argocd-server — (native mode) Argo CD's own UI, which shows a
#                          "LOG IN VIA KEYCLOAK" button and redirects to Keycloak.
#
# In EDGE mode we deliberately do NOT forward argocd-server (Argo CD trusts the
# proxy; direct access would bypass auth). In NATIVE mode we forward it because
# Argo CD does its own login.
#
# Ctrl-C stops all forwards.
# =============================================================================
set -euo pipefail
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"

MODE="native"
[ "${1:-}" = "--edge" ] && MODE="edge"

# /etc/hosts reminder — the issuer host must resolve on your machine too.
if ! grep -qE '^\s*127\.0\.0\.1\s+keycloak\.training\.local' /etc/hosts 2>/dev/null; then
  echo "WARNING: /etc/hosts has no 'keycloak.training.local' entry."
  echo "         The browser login redirect will fail without it. Add it with:"
  echo "           echo '127.0.0.1 keycloak.training.local' | sudo tee -a /etc/hosts"
  echo
fi

echo "Keycloak (login / admin) -> http://keycloak.training.local:8180"
if [ "$MODE" = "native" ]; then
  echo "Argo CD  (native login)  -> http://localhost:8081"
  echo
  echo "Open http://localhost:8081, click 'LOG IN VIA KEYCLOAK', then log in as"
  echo "  alice/password (role:admin) or bob/password (role:readonly)."
else
  echo "oauth2-proxy (entrypoint) -> http://localhost:4180"
  echo
  echo "Open http://localhost:4180 and log in as alice/password or bob/password."
fi
echo "Ctrl-C to stop."

cleanup() { kill 0 2>/dev/null || true; }
trap cleanup EXIT

kubectl -n keycloak port-forward svc/keycloak-keycloakx-http 8180:8180 >/dev/null 2>&1 &
if [ "$MODE" = "native" ]; then
  kubectl -n "${ARGOCD_NAMESPACE}" port-forward svc/argocd-server 8081:80 &
else
  kubectl -n "${ARGOCD_NAMESPACE}" port-forward svc/oauth2-proxy 4180:4180 &
fi
wait
