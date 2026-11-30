#!/usr/bin/env bash
# =============================================================================
# register-cluster.sh — Register the local (in-cluster) destination as a
# data-driven Argo CD cluster.
#
# This is the training-scale equivalent of registering a Gardener shoot in the
# source repo. The matrix ApplicationSet's `clusters` generator selects this
# object by its LABELS, and its template reads the repo coordinates from its
# ANNOTATIONS. Changing where manifests come from is therefore a data change
# here, not an edit to the ApplicationSet.
#
# Labels   -> used by the `clusters` generator selector (training=true)
# Annotations -> injected into the Application template (git_url, revision)
# =============================================================================
set -euo pipefail

ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
REPO_URL="${REPO_URL:-https://REPLACE-ME.example.com/your-fork/veloxity-trainings.git}"
REVISION="${REVISION:-main}"
# Directory prefix inside the repo where argocd-training/ lives (trailing slash,
# or empty if argocd-training/ is at the repo root). For the training repo the
# tree is at GitOps/argocd-training, so the default is "GitOps/".
REPO_BASE_PATH="${REPO_BASE_PATH:-GitOps/}"

# The in-cluster API endpoint Argo CD uses for the local cluster.
cat <<EOF | kubectl apply -f -
apiVersion: v1
kind: Secret
metadata:
  name: in-cluster
  namespace: ${ARGOCD_NAMESPACE}
  labels:
    argocd.argoproj.io/secret-type: cluster
    # Selected by the matrix ApplicationSet's clusters generator:
    training: "true"
  annotations:
    # Read by the ApplicationSet template (data-driven GitOps):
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

echo "Registered in-cluster destination:"
echo "  label      training=true"
echo "  annotation git_url=${REPO_URL}"
echo "  annotation revision=${REVISION}"
echo "  annotation repo_base_path=${REPO_BASE_PATH}"
