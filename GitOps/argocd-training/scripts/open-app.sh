#!/usr/bin/env bash
# open-app.sh — port-forward ONE workload (single-cluster local mode).
# Usage: ./scripts/open-app.sh <tenant> <app> <stage>
#   e.g. ./scripts/open-app.sh tenant-a podinfo  dev
#        ./scripts/open-app.sh tenant-b frontend prod
# podinfo listens on 9898, frontend on 8080; both are forwarded to localhost.
set -euo pipefail
tenant="${1:-}"; app="${2:-}"; stage="${3:-}"
if [ -z "$tenant" ] || [ -z "$app" ] || [ -z "$stage" ]; then
  echo "Usage: $0 <tenant> <app> <stage>"
  echo "  e.g. $0 tenant-a podinfo dev    (http://localhost:9898)"
  echo "       $0 tenant-b frontend prod  (http://localhost:8080)"
  exit 1
fi
ns="${tenant}-${app}-${stage}"
svc="${app}-${stage}"
case "$app" in
  podinfo)  port=9898 ;;
  frontend) port=8080 ;;
  *)        port=8080 ;;
esac
echo "${tenant}/${app} (${stage}) -> http://localhost:${port}   (Ctrl-C to stop)"
kubectl -n "${ns}" port-forward "svc/${svc}" "${port}:${port}"
