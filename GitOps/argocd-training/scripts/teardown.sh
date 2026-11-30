#!/usr/bin/env bash
# teardown.sh — delete the training kind cluster.
set -euo pipefail
CLUSTER_NAME="${CLUSTER_NAME:-gitops-training}"
echo "Deleting kind cluster '${CLUSTER_NAME}'..."
kind delete cluster --name "${CLUSTER_NAME}"
echo "Done."
