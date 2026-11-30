#!/usr/bin/env bash
# open-app.sh — port-forward ONE podinfo stage at a time.
# Usage: ./scripts/open-app.sh dev | staging | prod
# Opens http://localhost:9898 pointing at the chosen stage's Service.
set -euo pipefail
stage="${1:-}"
case "$stage" in
  dev|staging|prod) ;;
  *) echo "Usage: $0 dev|staging|prod"; exit 1 ;;
esac
ns="podinfo-${stage}"
svc="${stage}-podinfo"
echo "podinfo (${stage}) -> http://localhost:9898   (Ctrl-C to stop)"
kubectl -n "${ns}" port-forward "svc/${svc}" 9898:9898
