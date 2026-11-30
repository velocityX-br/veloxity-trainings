#!/usr/bin/env bash
# teardown.sh — delete the training kind cluster.
set -euo pipefail
CLUSTER_NAME="${CLUSTER_NAME:-gitops-training}"
if kind get clusters 2>/dev/null | grep -qx "${CLUSTER_NAME}"; then
  echo "Deleting kind cluster '${CLUSTER_NAME}'..."
  kind delete cluster --name "${CLUSTER_NAME}"
fi
echo "Done."
