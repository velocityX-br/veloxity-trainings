#!/usr/bin/env bash
# =============================================================================
# register-remote-clusters.sh — Register the dev/staging/prod WORKLOAD clusters
# as remote Argo CD clusters in the management cluster.
#
# For each workload cluster this script:
#   1. Creates an argocd-manager ServiceAccount + cluster-admin binding + token
#      inside that workload cluster (how Argo CD authenticates to it).
#   2. Builds an Argo CD cluster Secret in the MANAGEMENT cluster pointing at
#      the workload cluster's API endpoint on the shared kind docker network,
#      carrying:
#         label  training = "true"     -> selected by the ApplicationSet
#         label  stage    = <env>      -> picks values-<env>.yaml + namespace
#         annot  git_url / revision / repo_base_path  -> data-driven source
#
# Because each Secret's server is a DIFFERENT cluster API, dev/staging/prod are
# isolated at the Kubernetes level — the whole point of this change.
# =============================================================================
set -euo pipefail

MGMT_CONTEXT="${MGMT_CONTEXT:-kind-gitops-mgmt}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
REPO_URL="${REPO_URL:-https://github.com/velocityX-br/veloxity-trainings.git}"
REVISION="${REVISION:-main}"
REPO_BASE_PATH="${REPO_BASE_PATH:-GitOps/}"

# stage -> kind cluster name
declare -a STAGES=(dev staging prod)

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

for stage in "${STAGES[@]}"; do
  cluster="gitops-${stage}"
  ctx="kind-${cluster}"
  say "Registering ${cluster} as stage=${stage}"

  # 1. argocd-manager SA + token inside the workload cluster.
  kubectl --context "${ctx}" apply -f - >/dev/null <<EOF
apiVersion: v1
kind: ServiceAccount
metadata:
  name: argocd-manager
  namespace: kube-system
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: argocd-manager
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

  # Wait for the token to be populated.
  for _ in $(seq 1 20); do
    token="$(kubectl --context "${ctx}" -n kube-system get secret argocd-manager-token -o jsonpath='{.data.token}' 2>/dev/null || true)"
    [ -n "${token}" ] && break
    sleep 1
  done
  token="$(echo "${token}" | base64 -d)"
  ca="$(kubectl --context "${ctx}" -n kube-system get secret argocd-manager-token -o jsonpath='{.data.ca\.crt}')"

  # 2. The workload API endpoint reachable from the management cluster's pods.
  # kind clusters share the 'kind' docker network; use the control-plane
  # container's IP on that network and the internal API port 6443.
  node_ip="$(docker inspect -f '{{(index .NetworkSettings.Networks "kind").IPAddress}}' "${cluster}-control-plane")"
  server="https://${node_ip}:6443"

  # 3. Argo CD cluster Secret in the management cluster.
  kubectl --context "${MGMT_CONTEXT}" -n "${ARGOCD_NAMESPACE}" apply -f - >/dev/null <<EOF
apiVersion: v1
kind: Secret
metadata:
  name: cluster-${stage}
  namespace: ${ARGOCD_NAMESPACE}
  labels:
    argocd.argoproj.io/secret-type: cluster
    training: "true"
    stage: "${stage}"
  annotations:
    git_url: "${REPO_URL}"
    revision: "${REVISION}"
    repo_base_path: "${REPO_BASE_PATH}"
type: Opaque
stringData:
  name: "${stage}"
  server: "${server}"
  config: |
    {
      "bearerToken": "${token}",
      "tlsClientConfig": { "insecure": false, "caData": "${ca}" }
    }
EOF
  echo "  server=${server}  stage=${stage}"
done

say "Registered clusters in Argo CD"
kubectl --context "${MGMT_CONTEXT}" -n "${ARGOCD_NAMESPACE}" get secret \
  -l argocd.argoproj.io/secret-type=cluster \
  -L stage,training
