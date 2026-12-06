#!/usr/bin/env bash
# =============================================================================
# port-forward.sh — expose the observability endpoints on localhost.
#
#   :16686  jaeger          — trace UI (also the API the agent-chat backend
#                             links to via OTEL_UI_BASE_URL)
#   :4318   otel-collector  — OTLP HTTP ingest (OTEL_EXPORTER_OTLP_ENDPOINT);
#                             :4317 (gRPC) is also served by the same Service
#   :9090   prometheus      — metrics UI (OTLP-receiver + collector scrape)
#
# Ctrl-C stops all forwards. Ports already in use? Free them first — do NOT
# change the Service ports; local consumers (agent-chat) expect these numbers.
# =============================================================================
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-gitops-training}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
APP_NAMESPACE="${APP_NAMESPACE:-dev-ai-observability}"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

say "Port-forwards on kind-${CLUSTER_NAME} / ${APP_NAMESPACE}"
echo "  Jaeger UI      -> http://localhost:16686   (traces)"
echo "  OTLP ingest    -> http://localhost:4318    (send spans here)"
echo "  Prometheus UI  -> http://localhost:9090    (metrics)"
echo
echo "Ctrl-C to stop."

cleanup() { kill 0 2>/dev/null || true; }
trap cleanup EXIT

K="kubectl --context kind-${CLUSTER_NAME} -n ${APP_NAMESPACE}"
$K port-forward svc/jaeger 16686:16686 &
$K port-forward svc/otel-collector 4318:4318 &
$K port-forward svc/prometheus 9090:9090 &
wait
