#!/usr/bin/env bash
# =============================================================================
# register-cluster.sh — register the kagent kind cluster with the central Argo
# CD instance running in the gitops-training cluster.
#
# The resulting Argo CD cluster name is `kagent-dev`. Applications and the
# AppProject refer to this symbolic name, so recreating kind with a different
# container IP only requires rerunning this script.
#
# This is a local-lab credential: a service account token with cluster-admin is
# stored in the Argo CD cluster Secret. A production installation should use a
# narrowly-scoped, short-lived credential and a secret manager.
#
# Usage:
#   TARGET_KUBECONFIG=/tmp/kubeconfig-kagent \
#   ARGOCD_KUBECONFIG=/tmp/kubeconfig-gitops \
#     ./register-cluster.sh
#
# Optional environment:
#   TARGET_CONTEXT=kind-kagent
#   ARGOCD_CONTEXT=kind-gitops-training
#   ARGO_CLUSTER_NAME=kagent-dev
#   TARGET_SERVER=https://172.19.0.4:6443       # auto-detected by default
# =============================================================================
set -euo pipefail

TARGET_CONTEXT="${TARGET_CONTEXT:-kind-kagent}"
ARGOCD_CONTEXT="${ARGOCD_CONTEXT:-kind-gitops-training}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
ARGO_CLUSTER_NAME="${ARGO_CLUSTER_NAME:-kagent-dev}"
TARGET_KUBECONFIG="${TARGET_KUBECONFIG:-}"
ARGOCD_KUBECONFIG="${ARGOCD_KUBECONFIG:-}"

for cmd in kubectl jq; do
  command -v "$cmd" >/dev/null 2>&1 || {
    echo "ERROR: required command '$cmd' is not installed" >&2
    exit 1
  }
done

# Convenience defaults for the training laptop. Production users should point
# these at their normal kubeconfig files.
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

"${TARGET_KUBECTL[@]}" get --raw=/readyz >/dev/null
"${ARGOCD_KUBECTL[@]}" -n "${ARGOCD_NAMESPACE}" get deploy argocd-server >/dev/null

# A kind API server listening on 127.0.0.1 is not reachable from the other kind
# cluster. Use the control-plane container's address on the shared Docker
# network unless the caller supplied an explicit endpoint.
if [ -z "${TARGET_SERVER:-}" ]; then
  TARGET_NODE="${TARGET_NODE:-${TARGET_CONTEXT#kind-}-control-plane}"
  if command -v docker >/dev/null 2>&1 && \
     docker inspect "${TARGET_NODE}" >/dev/null 2>&1; then
    TARGET_IP="$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "${TARGET_NODE}")"
    [ -n "${TARGET_IP}" ] || {
      echo "ERROR: could not determine IP of ${TARGET_NODE}; set TARGET_SERVER" >&2
      exit 1
    }
    TARGET_SERVER="https://${TARGET_IP}:6443"
  else
    TARGET_SERVER="$("${TARGET_KUBECTL[@]}" config view --raw --minify \
      -o jsonpath='{.clusters[0].cluster.server}')"
    case "${TARGET_SERVER}" in
      *127.0.0.1*|*localhost*) 
        echo "ERROR: ${TARGET_SERVER} is not reachable from Argo CD; set TARGET_SERVER" >&2
        exit 1
        ;;
    esac
  fi
fi

say "Registering ${TARGET_CONTEXT} as Argo CD cluster '${ARGO_CLUSTER_NAME}' (${TARGET_SERVER})"

CA_DATA="$("${TARGET_KUBECTL[@]}" config view --raw --minify -o json \
  | jq -r '.clusters[0].cluster["certificate-authority-data"] // empty')"
if [ -z "${CA_DATA}" ]; then
  CA_FILE="$("${TARGET_KUBECTL[@]}" config view --raw --minify -o json \
    | jq -r '.clusters[0].cluster["certificate-authority"] // empty')"
  [ -n "${CA_FILE}" ] && [ -f "${CA_FILE}" ] || {
    echo "ERROR: cannot read cluster CA from ${TARGET_CONTEXT}" >&2
    exit 1
  }
  CA_DATA="$(base64 < "${CA_FILE}" | tr -d '\n')"
fi

"${TARGET_KUBECTL[@]}" apply -f - >/dev/null <<'EOF'
apiVersion: v1
kind: ServiceAccount
metadata:
  name: argocd-manager
  namespace: kube-system
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: argocd-manager-kagent-dev
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: cluster-admin
subjects:
  - kind: ServiceAccount
    name: argocd-manager
    namespace: kube-system
---
apiVersion: v1
kind: Secret
metadata:
  name: argocd-manager-token
  namespace: kube-system
  annotations:
    kubernetes.io/service-account.name: argocd-manager
type: kubernetes.io/service-account-token
EOF

TOKEN=""
for _ in $(seq 1 30); do
  TOKEN="$("${TARGET_KUBECTL[@]}" -n kube-system get secret argocd-manager-token \
    -o json 2>/dev/null | jq -r '.data.token // empty | @base64d')"
  [ -n "${TOKEN}" ] && break
  sleep 1
done
[ -n "${TOKEN}" ] || {
  echo "ERROR: service-account token was not issued" >&2
  exit 1
}

CONFIG_JSON="$(jq -cn --arg token "${TOKEN}" --arg ca "${CA_DATA}" \
  '{bearerToken: $token, tlsClientConfig: {caData: $ca}}')"

# Do not print CONFIG_JSON: it contains the bearer token.
"${ARGOCD_KUBECTL[@]}" apply -f - <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: cluster-${ARGO_CLUSTER_NAME}
  namespace: ${ARGOCD_NAMESPACE}
  labels:
    argocd.argoproj.io/secret-type: cluster
    app.kubernetes.io/part-of: kagent
type: Opaque
stringData:
  name: ${ARGO_CLUSTER_NAME}
  server: ${TARGET_SERVER}
  config: |
    ${CONFIG_JSON}
EOF

say "Cluster registered"
"${ARGOCD_KUBECTL[@]}" -n "${ARGOCD_NAMESPACE}" get secret "cluster-${ARGO_CLUSTER_NAME}" \
  -o jsonpath='{.data.name}' | base64 -d
printf '\n'
