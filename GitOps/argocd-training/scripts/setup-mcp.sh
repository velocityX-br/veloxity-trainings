#!/usr/bin/env bash
# =============================================================================
# setup-mcp.sh — Wire the argoproj-labs ArgoCD MCP server to the LOCAL training
# cluster so AI tooling can query Argo CD read-only. See docs/argocd-mcp.md.
#
# What it does (idempotent):
#   1. Ensure the local `admin` account may mint API tokens (apiKey). This is
#      baked into cluster-config/argocd-values.yaml, so a fresh install already
#      has it; this step only patches/ restarts if a cluster predates that.
#   2. Start a self-healing `kubectl port-forward` exposing argocd-server on
#      127.0.0.1:${MCP_PORT} (the chart keeps the service ClusterIP-only).
#   3. Mint a persistent API token for `admin` via the REST API.
#   4. Print the exact MCP env block to paste into your OpenCode config
#      (the config lives OUTSIDE this repo and is never committed).
#
# Usage:
#   ./scripts/setup-mcp.sh
#   MCP_PORT=8090 ./scripts/setup-mcp.sh
#
# Note: this configures READ-ONLY access (MCP_READ_ONLY=true). The token is a
# secret — paste it into your local config only, do not commit it.
# =============================================================================
set -euo pipefail

ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
MCP_PORT="${MCP_PORT:-8090}"
PF_DIR="${PF_DIR:-${HOME}/.argocd-pf}"
PF_SCRIPT="${PF_DIR}/keep-${MCP_PORT}.sh"
BASE_URL="http://127.0.0.1:${MCP_PORT}"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31mERROR: %s\033[0m\n' "$*" >&2; exit 1; }

command -v kubectl >/dev/null || die "kubectl not found"
command -v python3 >/dev/null || die "python3 not found"

# ---- 1. Ensure admin can mint API tokens ------------------------------------
say "Ensuring 'admin' has the apiKey capability"
current="$(kubectl -n "${ARGOCD_NAMESPACE}" get cm argocd-cm \
  -o jsonpath='{.data.accounts\.admin}' 2>/dev/null || true)"
if [[ "${current}" == *apiKey* ]]; then
  echo "  already enabled (accounts.admin='${current}')"
else
  echo "  patching argocd-cm (accounts.admin=apiKey, login) and restarting server"
  kubectl -n "${ARGOCD_NAMESPACE}" patch cm argocd-cm --type merge \
    -p '{"data":{"accounts.admin":"apiKey, login"}}'
  kubectl -n "${ARGOCD_NAMESPACE}" rollout restart deploy/argocd-server
  kubectl -n "${ARGOCD_NAMESPACE}" rollout status deploy/argocd-server --timeout=120s
fi

# ---- 2. Self-healing port-forward on 127.0.0.1:MCP_PORT ---------------------
say "Starting self-healing port-forward on ${BASE_URL}"
if pgrep -f "keep-${MCP_PORT}.sh" >/dev/null 2>&1; then
  echo "  keeper already running"
else
  mkdir -p "${PF_DIR}"
  cat > "${PF_SCRIPT}" <<EOF
#!/usr/bin/env bash
# Keep a port-forward to the local training Argo CD alive for the ArgoCD MCP.
while true; do
  kubectl -n "${ARGOCD_NAMESPACE}" port-forward --address 127.0.0.1 \\
    svc/argocd-server ${MCP_PORT}:80 >/dev/null 2>&1
  sleep 2
done
EOF
  chmod +x "${PF_SCRIPT}"
  nohup "${PF_SCRIPT}" >/dev/null 2>&1 &
  disown || true
  echo "  launched ${PF_SCRIPT}"
fi

# Wait for the forward to answer.
for _ in $(seq 1 15); do
  code="$(curl -sk --max-time 3 -o /dev/null -w '%{http_code}' "${BASE_URL}/healthz" || true)"
  [[ "${code}" == "200" ]] && break
  sleep 1
done
[[ "${code:-}" == "200" ]] || die "Argo CD not reachable on ${BASE_URL} (is it installed? run ./scripts/install.sh)"
echo "  ${BASE_URL}/healthz -> 200"

# ---- 3. Mint a persistent API token for admin -------------------------------
say "Minting an API token for 'admin'"
PW="$(kubectl -n "${ARGOCD_NAMESPACE}" get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 -d)"
SESSION="$(curl -sk -H 'Content-Type: application/json' "${BASE_URL}/api/v1/session" \
  -d "{\"username\":\"admin\",\"password\":\"${PW}\"}" \
  | python3 -c 'import sys,json;print(json.load(sys.stdin).get("token",""))')"
[[ -n "${SESSION}" ]] || die "session login failed"
TOKEN="$(curl -sk -H 'Content-Type: application/json' -H "Authorization: Bearer ${SESSION}" \
  "${BASE_URL}/api/v1/account/admin/token" -d '{}' \
  | python3 -c 'import sys,json;print(json.load(sys.stdin).get("token",""))')"
[[ -n "${TOKEN}" ]] || die "token generation failed (is apiKey enabled for admin?)"

# Sanity check: the token can list applications.
apps="$(curl -sk -H "Authorization: Bearer ${TOKEN}" "${BASE_URL}/api/v1/applications" \
  | python3 -c 'import sys,json;print(len(json.load(sys.stdin).get("items",[])))')"
echo "  token OK — can see ${apps} application(s)"

# ---- 4. Print the MCP config block ------------------------------------------
say "Add this MCP server to your OpenCode config (outside this repo):"
cat <<EOF

  "io.github.argoproj-labs/mcp-for-argocd": {
    "type": "local",
    "command": ["npx", "-y", "argocd-mcp", "stdio"],
    "enabled": true,
    "environment": {
      "ARGOCD_BASE_URL": "${BASE_URL}/",
      "ARGOCD_API_TOKEN": "${TOKEN}",
      "MCP_READ_ONLY": "true"
    }
  }

  * ARGOCD_API_TOKEN is a secret — keep it in your local config only.
  * The port-forward keeper (${PF_SCRIPT}) must stay running for the MCP to
    reach Argo CD. It does NOT survive a reboot — rerun this script afterwards.
  * Restart OpenCode (or reload MCP servers) so the new environment is picked up.
EOF
