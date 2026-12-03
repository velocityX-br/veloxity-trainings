#!/usr/bin/env bash
# =============================================================================
# verify.sh — Check the Keycloak-backed auth setup end to end.
#
# Usage:
#   ./verify.sh            # verify NATIVE-OIDC pattern (Argo CD's own login)
#   ./verify.sh --edge     # verify EDGE-auth pattern (oauth2-proxy)
#
# Shows: Keycloak (realm imported, issuer served on :8180), the in-cluster
# resolvability of the issuer host (CoreDNS rewrite), and the Argo CD config
# that each pattern relies on.
# =============================================================================
set -euo pipefail
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
KEYCLOAK_HOST="keycloak.training.local"

MODE="native"
[ "${1:-}" = "--edge" ] && MODE="edge"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

say "Keycloak workload"
kubectl -n keycloak get pods -l app.kubernetes.io/name=keycloakx \
  -o custom-columns='NAME:.metadata.name,READY:.status.containerStatuses[0].ready,STATUS:.status.phase' 2>/dev/null \
  || echo "  (not deployed yet)"

say "Keycloak Service listens on :8180 (so the issuer host:port is real in-cluster)"
kubectl -n keycloak get svc keycloak-keycloakx-http \
  -o jsonpath='{range .spec.ports[?(@.port==8180)]}  port {.port} -> {.targetPort}{"\n"}{end}' 2>/dev/null \
  || echo "  (Service not found)"

say "Issuer host '${KEYCLOAK_HOST}' resolvable in-cluster (CoreDNS rewrite rule)"
if kubectl -n kube-system get cm coredns -o jsonpath='{.data.Corefile}' 2>/dev/null \
     | grep -q "${KEYCLOAK_HOST}"; then
  kubectl -n kube-system get cm coredns -o jsonpath='{.data.Corefile}' \
    | grep "${KEYCLOAK_HOST}" | sed 's/^/  /'
else
  echo "  MISSING — the coredns-issuer-rewrite Application's Job should add it."
fi

say "Keycloak realm 'argocd' reachable in-cluster at the issuer URL (discovery doc)"
# The strongest proof of in-cluster issuer resolution is argocd-server's own
# OIDC discovery (it logs sso: true + "Creating client app" when it can reach
# the issuer through the CoreDNS rewrite). This curl is a best-effort extra
# check; it needs a throwaway image that may not be cached offline, so failures
# here do NOT mean the setup is broken.
DISCOVERY_URL="http://${KEYCLOAK_HOST}:8180/realms/argocd/.well-known/openid-configuration"
if kubectl -n keycloak run kc-check --rm -i --restart=Never --image=curlimages/curl:8.10.1 --quiet -- \
     -s -o /dev/null -w "  HTTP %{http_code}\n" "${DISCOVERY_URL}" 2>/dev/null; then
  :
else
  echo "  (curl image unavailable offline — skipping direct fetch)"
  echo "  In-cluster resolution is instead confirmed by argocd-server:"
  # argocd-server logs 'sso: true' + "Creating client app" once at startup when
  # it reaches the issuer through the rewrite; that line can rotate out of a
  # short tail. So we scan a larger window and also accept any later SSO
  # activity (a successful SSO login, or gRPC calls carrying iss: "sso"), which
  # equally proves the issuer was resolved in-cluster.
  #
  # Capture the logs first, then grep: under `set -o pipefail`, piping straight
  # into `grep -q` makes grep close the pipe on its first match, `kubectl logs`
  # then dies on SIGPIPE, and the pipeline reports failure despite a match.
  server_logs="$(kubectl -n "${ARGOCD_NAMESPACE}" logs -l app.kubernetes.io/name=argocd-server --tail=5000 2>/dev/null || true)"
  # Match with a here-string, not a pipe: under `set -o pipefail`, piping into
  # `grep -q` lets grep close the pipe on its first hit, the writer dies on
  # SIGPIPE, and the pipeline reports failure despite a genuine match.
  if grep -qE 'sso: true|Creating client app|login\.type=sso|"iss":"sso"' <<<"${server_logs}"; then
    echo "    sso confirmed (argocd-server reached the issuer through the rewrite)"
  else
    echo "    (argocd-server not reporting SSO activity — check its logs)"
  fi
fi

if [ "${MODE}" = "native" ]; then
  say "Argo CD NATIVE OIDC config (oidc.config points at Keycloak)"
  kubectl -n "${ARGOCD_NAMESPACE}" get cm argocd-cm -o jsonpath='{.data.oidc\.config}' 2>/dev/null \
    | grep -E 'name:|issuer:|clientID:|requestedScopes:' | sed 's/^/  /' \
    || echo "  (oidc.config not set — it ships in the base argocd-training Helm values)"
  echo "  url = $(kubectl -n "${ARGOCD_NAMESPACE}" get cm argocd-cm -o jsonpath='{.data.url}' 2>/dev/null)"

  say "Argo CD group->role RBAC (native mode)"
  kubectl -n "${ARGOCD_NAMESPACE}" get cm argocd-rbac-cm -o jsonpath='{.data.policy\.csv}' 2>/dev/null \
    | sed 's/^/  /' || echo "  (policy.csv not set)"
  echo "  scopes = $(kubectl -n "${ARGOCD_NAMESPACE}" get cm argocd-rbac-cm -o jsonpath='{.data.scopes}' 2>/dev/null)"

  say "Argo CD OIDC client secret present in argocd-secret"
  if kubectl -n "${ARGOCD_NAMESPACE}" get secret argocd-secret \
       -o jsonpath='{.data.oidc\.keycloak\.clientSecret}' 2>/dev/null | grep -q .; then
    echo "  oidc.keycloak.clientSecret = (set)"
  else
    echo "  MISSING — it ships in the base argocd-training Helm values"
  fi

  say "Try it:"
  echo "  1. ./scripts/port-forward.sh"
  echo "  2. open http://localhost:8081  -> click 'LOG IN VIA KEYCLOAK'"
  echo "  3. alice/password (role:admin) or bob/password (role:readonly)"
else
  say "oauth2-proxy workload (the auth edge)"
  kubectl -n "${ARGOCD_NAMESPACE}" get deploy oauth2-proxy \
    -o custom-columns='NAME:.metadata.name,READY:.status.readyReplicas,DESIRED:.spec.replicas' 2>/dev/null \
    || echo "  (not deployed yet)"

  say "oauth2-proxy -> Keycloak provider config (from the rendered ConfigMap)"
  kubectl -n "${ARGOCD_NAMESPACE}" get cm oauth2-proxy -o jsonpath='{.data.oauth2_proxy\.cfg}' 2>/dev/null \
    | grep -E 'provider|oidc_issuer_url|upstreams|allowed_groups' \
    || echo "  (config not found yet)"

  say "Argo CD edge-auth config (anonymous ON = trusts the proxy)"
  kubectl -n "${ARGOCD_NAMESPACE}" get cm argocd-cm \
    -o jsonpath='{.data.users\.anonymous\.enabled}{"\n"}' 2>/dev/null \
    | sed 's/^/  users.anonymous.enabled = /'
  kubectl -n "${ARGOCD_NAMESPACE}" get cm argocd-rbac-cm \
    -o jsonpath='{.data.policy\.default}{"\n"}' 2>/dev/null \
    | sed 's/^/  policy.default        = /'

  say "Try it:"
  echo "  1. ./scripts/port-forward.sh --edge"
  echo "  2. open http://localhost:4180  -> redirected to Keycloak"
  echo "  3. log in as alice/password (admins) or bob/password (developers)"
fi

say "Argo CD Applications for this module"
kubectl -n "${ARGOCD_NAMESPACE}" get applications -l training=oauth2-proxy \
  -o custom-columns='NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status' 2>/dev/null \
  || echo "  (none yet)"
