#!/usr/bin/env bash
# =============================================================================
# register-clusters.sh — Register destination clusters for the podinfo
# ApplicationSet, in either topology. The ApplicationSet manifest is identical
# for both; only the labels on the cluster Secret(s) differ.
#
# The ISOLATION dimension is the ENVIRONMENT (dev / staging / prod). A cluster
# opts in to the stage(s) it hosts by labelling its Secret stage-<stage>=true.
#
#   MODE=local  (default)
#     Registers the in-cluster destination and labels it with ALL stages
#     (stage-dev/staging/prod). Every discovered app therefore deploys here,
#     each into its own <stage>-<app> namespace. Ideal for a laptop.
#
#   MODE=prod
#     Registers three EXTERNAL clusters (contexts in STAGE_CONTEXTS), each with
#     exactly one stage label, giving true cluster-level isolation. Run this
#     from the management cluster context; it mints an argocd-manager token in
#     each workload cluster. Set:
#       STAGE_CONTEXTS="dev=kind-foo-dev staging=... prod=..."
#       MGMT_CONTEXT=<argocd cluster context>
#
# Source coordinates are written as annotations (data-driven):
#   git_url / revision / repo_base_path
# =============================================================================
set -euo pipefail

MODE="${MODE:-local}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
REPO_URL="${REPO_URL:-https://github.com/velocityX-br/veloxity-trainings.git}"
REVISION="${REVISION:-main}"
REPO_BASE_PATH="${REPO_BASE_PATH:-GitOps/}"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

register_local() {
  say "MODE=local — one cluster hosts all three stages"
  kubectl apply -f - <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: in-cluster
  namespace: ${ARGOCD_NAMESPACE}
  labels:
    argocd.argoproj.io/secret-type: cluster
    training: "true"
    # This single cluster opts in to all stages, so every discovered app
    # (podinfo, frontend) deploys here, each into its own <stage>-<app> ns.
    stage-dev: "true"
    stage-staging: "true"
    stage-prod: "true"
  annotations:
    git_url: "${REPO_URL}"
    revision: "${REVISION}"
    repo_base_path: "${REPO_BASE_PATH}"
type: Opaque
stringData:
  name: in-cluster
  server: https://kubernetes.default.svc
  config: |
    {"tlsClientConfig":{"insecure":false}}
EOF
  echo "Registered in-cluster with stage-dev/staging/prod=true"
}

register_one_remote() {
  # $1 = stage, $2 = workload kube-context
  local stage="$1" ctx="$2"
  local cluster
  cluster="$(kubectl config view -o jsonpath="{.contexts[?(@.name=='${ctx}')].context.cluster}")"
  say "MODE=prod — registering ${ctx} as stage=${stage}"

  kubectl --context "${ctx}" apply -f - >/dev/null <<EOF
apiVersion: v1
kind: ServiceAccount
metadata: { name: argocd-manager, namespace: kube-system }
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata: { name: argocd-manager }
roleRef: { apiGroup: rbac.authorization.k8s.io, kind: ClusterRole, name: cluster-admin }
subjects: [{ kind: ServiceAccount, name: argocd-manager, namespace: kube-system }]
---
apiVersion: v1
kind: Secret
metadata:
  name: argocd-manager-token
  namespace: kube-system
  annotations: { kubernetes.io/service-account.name: argocd-manager }
type: kubernetes.io/service-account-token
EOF

  local token ca server
  for _ in $(seq 1 20); do
    token="$(kubectl --context "${ctx}" -n kube-system get secret argocd-manager-token -o jsonpath='{.data.token}' 2>/dev/null || true)"
    [ -n "${token}" ] && break; sleep 1
  done
  token="$(echo "${token}" | base64 -d)"
  ca="$(kubectl --context "${ctx}" -n kube-system get secret argocd-manager-token -o jsonpath='{.data.ca\.crt}')"
  # Reachable API endpoint for the workload cluster (override via STAGE_SERVER_<stage>).
  server="$(kubectl config view -o jsonpath="{.clusters[?(@.name=='${cluster}')].cluster.server}")"

  kubectl --context "${MGMT_CONTEXT}" -n "${ARGOCD_NAMESPACE}" apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: cluster-${stage}
  namespace: ${ARGOCD_NAMESPACE}
  labels:
    argocd.argoproj.io/secret-type: cluster
    training: "true"
    stage-${stage}: "true"
  annotations:
    git_url: "${REPO_URL}"
    revision: "${REVISION}"
    repo_base_path: "${REPO_BASE_PATH}"
type: Opaque
stringData:
  name: "${stage}"
  server: "${server}"
  config: |
    { "bearerToken": "${token}", "tlsClientConfig": { "insecure": false, "caData": "${ca}" } }
EOF
  echo "  ${stage} -> ${server}"
}

case "${MODE}" in
  local) register_local ;;
  prod)
    : "${MGMT_CONTEXT:?set MGMT_CONTEXT to the Argo CD cluster context}"
    : "${STAGE_CONTEXTS:?set STAGE_CONTEXTS, e.g. 'dev=kind-x-dev staging=kind-x-staging prod=kind-x-prod'}"
    for pair in ${STAGE_CONTEXTS}; do
      register_one_remote "${pair%%=*}" "${pair##*=}"
    done
    ;;
  *) echo "Unknown MODE='${MODE}' (use local|prod)"; exit 1 ;;
esac

say "Cluster Secrets in Argo CD"
kubectl -n "${ARGOCD_NAMESPACE}" get secret \
  -l argocd.argoproj.io/secret-type=cluster \
  -L training,stage-dev,stage-staging,stage-prod 2>/dev/null || true
