#!/usr/bin/env bash
# =============================================================================
# verify.sh — check the ai-observability module end to end.
#
# Shows: the Argo CD apps (root + child + project isolation), the workloads,
# and — if the port-forwards are up — the liveness of Jaeger / the collector.
# =============================================================================
set -euo pipefail

CLUSTER_NAME="${CLUSTER_NAME:-gitops-training}"
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
APP_NAMESPACE="${APP_NAMESPACE:-dev-ai-observability}"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

K="kubectl --context kind-${CLUSTER_NAME}"

say "Argo CD Applications (this module)"
$K -n "${ARGOCD_NAMESPACE}" get application \
  ai-observability-root-app ai-observability-dev \
  -o custom-columns='NAME:.metadata.name,PROJECT:.spec.project,SYNC:.status.sync.status,HEALTH:.status.health.status' \
  2>/dev/null || echo "  (not installed yet — run ./scripts/install.sh)"

say "AppProject isolation (destinations this project may deploy into)"
$K -n "${ARGOCD_NAMESPACE}" get appproject ai-observability \
  -o custom-columns='NAME:.metadata.name,NAMESPACES:.spec.destinations[*].namespace,SOURCEREPOS:.spec.sourceRepos[*]' \
  2>/dev/null || echo "  (missing — check bootstrap/applications/project.yaml)"

say "Workloads in ${APP_NAMESPACE}"
$K -n "${APP_NAMESPACE}" get pods \
  -o custom-columns='NAME:.metadata.name,READY:.status.containerStatuses[0].ready,STATUS:.status.phase,RESTARTS:.status.containerStatuses[0].restartCount' \
  2>/dev/null || echo "  (namespace empty — app not synced yet)"

say "Services"
$K -n "${APP_NAMESPACE}" get svc 2>/dev/null | sed 's/^/  /' || true

say "Endpoint liveness (needs ./scripts/port-forward.sh running)"
probe() {
  code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 "$1" 2>/dev/null || echo 000)"
  case "$code" in
    200) verdict="OK" ;;
    405) verdict="OK (GET not allowed — this is an OTLP ingest, POST spans here)" ;;
    *)   verdict="NOT REACHABLE (is port-forward up?)" ;;
  esac
  printf '  %-35s %s\n' "$1" "$verdict"
}
probe http://127.0.0.1:16686/
probe http://127.0.0.1:4318/v1/traces
probe http://127.0.0.1:9090/-/ready

say "Collector self-metrics flowing into Prometheus (last scrape target states)"
$K -n "${APP_NAMESPACE}" run prom-check --rm -i --restart=Never \
  --image=dockerio.int.repositories.cloud.sap/curlimages/curl:8.10.1 --quiet -- \
  -s http://prometheus:9090/api/v1/targets 2>/dev/null \
  | python3 -c 'import json,sys; ts=json.load(sys.stdin)["data"]["activeTargets"]; [print(f"  {t[\"scrapeUrl\"]}: {t[\"health\"]}") for t in ts]' \
  2>/dev/null || echo "  (curl probe unavailable offline — check the Prometheus UI instead)"
