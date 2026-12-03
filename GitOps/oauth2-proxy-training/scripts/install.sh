#!/usr/bin/env bash
# =============================================================================
# install.sh — bootstrap the Keycloak-backed auth layer onto an existing Argo
# CD training cluster. Almost everything is DECLARATIVE and GitOps-managed; this
# script only applies the root app-of-apps and waits for it to converge.
#
# WHAT IS DECLARATIVE (restored automatically on reboot, no script needed):
#   - Keycloak (chart + values + realm import) ....... Argo CD Application
#   - oauth2-proxy (chart + values + secret) ......... Argo CD Application
#   - CoreDNS issuer-host `rewrite` rule ............. Argo CD Application (Job)
#   - Argo CD NATIVE OIDC config (oidc.config / RBAC /
#     client secret) ................................. baked into the base
#         argocd-training Helm values
#         (cluster-config/argocd-values.yaml) — part of the Argo CD release, so
#         it comes back when the release reconciles on boot.
#
# PATTERN:
#   The DEFAULT (declarative) pattern is NATIVE OIDC: Argo CD's own login page
#   shows "LOG IN VIA KEYCLOAK". This is what survives a machine restart with no
#   manual step.
#
#   ./install.sh            Bootstrap native OIDC (default).
#   ./install.sh --edge     ALSO flip Argo CD to the oauth2-proxy EDGE pattern
#                           (anonymous + read-only RBAC). This is an imperative
#                           override of the declarative native-OIDC config and
#                           is NOT persisted — use it to demo edge auth, then
#                           re-run ./install.sh to return to native OIDC.
#
# PREREQUISITE: the argocd-training module is installed (kind cluster + Argo CD
# with the OIDC values). If you installed it before this change, re-run its
# install so the new Argo CD values take effect:
#     cd ../argocd-training && ./scripts/install.sh
#
# Usage:
#   ./install.sh [--edge]
#   REPO_URL=https://github.com/you/repo.git REVISION=main ./install.sh
# =============================================================================
set -euo pipefail

MODE="native"
[ "${1:-}" = "--edge" ] && MODE="edge"

CLUSTER_NAME="${CLUSTER_NAME:-gitops-training}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
KEYCLOAK_HOST="keycloak.training.local"

REPO_URL="${REPO_URL:-https://github.com/velocityX-br/veloxity-trainings.git}"
REVISION="${REVISION:-main}"
REPO_BASE_PATH="${REPO_BASE_PATH:-GitOps/}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

# ---- 0. Sanity: the Argo CD training cluster must exist ---------------------
if ! kubectl --context "kind-${CLUSTER_NAME}" get ns "${ARGOCD_NAMESPACE}" >/dev/null 2>&1; then
  echo "ERROR: namespace '${ARGOCD_NAMESPACE}' not found on kind-${CLUSTER_NAME}."
  echo "       Install the base module first:  cd ../argocd-training && ./scripts/install.sh"
  exit 1
fi
kubectl config use-context "kind-${CLUSTER_NAME}" >/dev/null

# ---- 1. Apply the root app-of-apps (everything flows from Git) --------------
# This creates the Keycloak, oauth2-proxy, and coredns-issuer-rewrite child
# Applications. The CoreDNS Job makes keycloak.training.local resolvable
# in-cluster (rewrite -> Keycloak Service), and the Argo CD native-OIDC config
# is already present via the base Helm values — nothing is patched here.
say "Applying root app-of-apps (Keycloak + oauth2-proxy + CoreDNS rewrite)"
sed -e "s#REPO_URL#${REPO_URL}#" -e "s#REVISION#${REVISION}#" \
    -e "s#REPO_BASE_PATH#${REPO_BASE_PATH}#" \
  "${ROOT_DIR}/bootstrap/000-root-app.yaml" | kubectl apply -f -

say "Waiting for Keycloak (realm import can take a minute on first boot)"
kubectl -n keycloak rollout status statefulset/keycloak-keycloakx --timeout=5m 2>/dev/null \
  || echo "  (Keycloak not ready yet — check: kubectl -n keycloak get pods)"

# ---- 2. (Optional) imperative EDGE override ---------------------------------
if [ "${MODE}" = "edge" ]; then
  say "Flipping Argo CD to EDGE auth (imperative, NOT persisted)"
  kubectl -n "${ARGOCD_NAMESPACE}" patch configmap argocd-cm --type merge --patch "$(cat <<'EOF'
data:
  url: "http://localhost:4180"
  users.anonymous.enabled: "true"
  dex.config: ""
EOF
)"
  # Hide native-OIDC keys for the edge demo.
  kubectl -n "${ARGOCD_NAMESPACE}" patch configmap argocd-cm --type json \
    -p '[{"op":"remove","path":"/data/oidc.config"}]' 2>/dev/null || true
  kubectl -n "${ARGOCD_NAMESPACE}" patch configmap argocd-rbac-cm --type merge --patch "$(cat <<'EOF'
data:
  policy.default: "role:readonly"
  scopes: "[groups]"
EOF
)"
  say "Restarting argocd-server to pick up the edge config"
  kubectl -n "${ARGOCD_NAMESPACE}" rollout restart deploy/argocd-server
  kubectl -n "${ARGOCD_NAMESPACE}" rollout status  deploy/argocd-server --timeout=3m
  kubectl -n "${ARGOCD_NAMESPACE}" rollout status deploy/oauth2-proxy --timeout=3m 2>/dev/null \
    || echo "  (oauth2-proxy not ready yet)"
fi

# ---- 3. Next steps ----------------------------------------------------------
say "Done (${MODE} mode). Next steps:"
cat <<EOF

  1. Add the issuer host to YOUR /etc/hosts (once), so the browser can resolve it:
       echo '127.0.0.1 ${KEYCLOAK_HOST}' | sudo tee -a /etc/hosts

  2. Open the port-forwards:
EOF
if [ "${MODE}" = "edge" ]; then
cat <<EOF
       ./scripts/port-forward.sh --edge

  3. Open Argo CD THROUGH THE PROXY:
       http://localhost:4180
     You will be redirected to Keycloak. Log in as:
       alice / password   (group argocd-admins)
       bob   / password   (group argocd-developers)

  NOTE: edge mode is an imperative override. Re-run ./install.sh (no flag) to
        return to the declarative native-OIDC pattern.
EOF
else
cat <<EOF
       ./scripts/port-forward.sh

  3. Open Argo CD's OWN login page:
       http://localhost:8081
     Click "LOG IN VIA KEYCLOAK" -> redirected to Keycloak. Log in as:
       alice / password   (argocd-admins -> role:admin)
       bob   / password   (argocd-developers -> role:readonly)

  This native-OIDC config is declarative (base Argo CD Helm values + CoreDNS
  Application), so it is restored automatically after a machine restart.
EOF
fi
cat <<EOF

  * Verify everything:        ./scripts/verify.sh
  * Keycloak admin console:   http://${KEYCLOAK_HOST}:8180/admin/  (admin / admin)

  Pulling manifests from ${REPO_URL} @ ${REVISION} (base '${REPO_BASE_PATH}')
EOF
