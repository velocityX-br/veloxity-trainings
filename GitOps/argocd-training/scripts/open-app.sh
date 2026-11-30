#!/usr/bin/env bash
# open-app.sh — port-forward ONE podinfo stage, on its OWN cluster.
# Usage: ./scripts/open-app.sh dev | staging | prod
# Opens http://localhost:9898 against the chosen workload cluster.
set -euo pipefail
stage="${1:-}"
case "$stage" in
  dev|staging|prod) ;;
  *) echo "Usage: $0 dev|staging|prod"; exit 1 ;;
esac
ctx="kind-gitops-${stage}"
ns="podinfo-${stage}"
svc="podinfo-${stage}"
echo "podinfo (${stage}) on cluster ${ctx} -> http://localhost:9898  (Ctrl-C to stop)"
kubectl --context "${ctx}" -n "${ns}" port-forward "svc/${svc}" 9898:9898
