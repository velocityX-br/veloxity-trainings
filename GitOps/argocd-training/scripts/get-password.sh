#!/usr/bin/env bash
# get-password.sh — print the initial Argo CD admin password (mgmt cluster).
set -euo pipefail
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
MGMT_CONTEXT="${MGMT_CONTEXT:-kind-gitops-mgmt}"
kubectl --context "${MGMT_CONTEXT}" -n "${ARGOCD_NAMESPACE}" \
  get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
echo
