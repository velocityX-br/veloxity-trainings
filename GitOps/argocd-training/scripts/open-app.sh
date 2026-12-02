#!/usr/bin/env bash
# open-app.sh — port-forward ONE workload (single-cluster local mode).
# Usage: ./scripts/open-app.sh <app> <stage>
#   e.g. ./scripts/open-app.sh podinfo  dev
#        ./scripts/open-app.sh frontend prod
# podinfo listens on 9898, frontend on 8080; both are forwarded to localhost.
set -euo pipefail
app="${1:-}"; stage="${2:-}"
if [ -z "$app" ] || [ -z "$stage" ]; then
  echo "Usage: $0 <app> <stage>"
  echo "  e.g. $0 podinfo dev     (http://localhost:9898)"
  echo "       $0 frontend prod   (http://localhost:8080)"
  exit 1
fi
ns="${stage}-${app}"
svc="${app}-${stage}"
case "$app" in
  podinfo)  port=9898 ;;
  frontend) port=8080 ;;
  *)        port=8080 ;;
esac
echo "${app} (${stage}) -> http://localhost:${port}   (Ctrl-C to stop)"
kubectl -n "${ns}" port-forward "svc/${svc}" "${port}:${port}"
