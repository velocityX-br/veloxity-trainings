#!/usr/bin/env bash
# teardown.sh — delete all 4 training kind clusters.
set -euo pipefail
for c in gitops-mgmt gitops-dev gitops-staging gitops-prod; do
  if kind get clusters 2>/dev/null | grep -qx "$c"; then
    echo "Deleting kind cluster '$c'..."
    kind delete cluster --name "$c"
  fi
done
echo "Done."
