#!/usr/bin/env bash
# =============================================================================
# package-charts.sh — turn the upstream chart templates into charts Argo CD can
# render directly from Git.
#
# Upstream intentionally ignores helm/*/Chart.yaml, Chart.lock and charts/*.tgz
# because release CI generates them. Argo CD's Git source does not run the
# Makefile, so this repository commits those generated artifacts.
#
# The chart version is intentionally independent from the image tags in
# values/dev.yaml: syncing a new source revision must not silently deploy an
# image that has not been built and published.
#
# Usage:
#   ./package-charts.sh
#   KAGENT_CHART_VERSION=v1.0.0-rc4 ./package-charts.sh
# =============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GITOPS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
HELM_DIR="$(cd "${GITOPS_DIR}/../helm" && pwd)"
VERSION_FILE="${GITOPS_DIR}/chart-version"

for cmd in envsubst helm; do
  command -v "$cmd" >/dev/null 2>&1 || {
    echo "ERROR: required command '$cmd' is not installed" >&2
    exit 1
  }
done

VERSION="${KAGENT_CHART_VERSION:-$(tr -d '[:space:]' < "${VERSION_FILE}")}"
if [ -z "${VERSION}" ]; then
  echo "ERROR: chart version is empty (set KAGENT_CHART_VERSION or ${VERSION_FILE})" >&2
  exit 1
fi

# Keep the file used by the sync script as the single source of truth.
if [ "${VERSION}" != "$(tr -d '[:space:]' < "${VERSION_FILE}")" ]; then
  printf '%s\n' "${VERSION}" > "${VERSION_FILE}"
fi

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

say "Stamping kagent charts with version ${VERSION}"
export VERSION
for chart in kagent-crds kagent; do
  template="${HELM_DIR}/${chart}/Chart-template.yaml"
  [ -f "${template}" ] || {
    echo "ERROR: missing ${template}" >&2
    exit 1
  }
  envsubst < "${template}" > "${HELM_DIR}/${chart}/Chart.yaml"
done

say "Resolving chart dependencies"
# Recreate the vendored dependency directory so stale charts cannot survive a
# dependency version change. The lockfile and archives are committed for a
# reproducible Argo CD render.
rm -rf "${HELM_DIR}/kagent/charts"
if grep -q '^dependencies:' "${HELM_DIR}/kagent/Chart.yaml"; then
  helm dependency update "${HELM_DIR}/kagent"
fi

say "Linting charts"
helm lint "${HELM_DIR}/kagent-crds"
helm lint "${HELM_DIR}/kagent" \
  --namespace kagent \
  --values "${GITOPS_DIR}/values/dev.yaml"

say "Render check"
RENDERED="$(mktemp -t kagent-render.XXXXXX.yaml)"
trap 'rm -f "${RENDERED}"' EXIT
helm template kagent "${HELM_DIR}/kagent" \
  --namespace kagent \
  --values "${GITOPS_DIR}/values/dev.yaml" \
  > "${RENDERED}"

# Guard against accidentally committing a provider key in values or templates.
if grep -Eq '^[[:space:]]*apiKey:[[:space:]]*[^[:space:]#]+' "${RENDERED}"; then
  echo "ERROR: rendered output contains an inline apiKey; use apiKeySecretRef" >&2
  exit 1
fi

printf 'Rendered %s Kubernetes manifest lines.\n' "$(wc -l < "${RENDERED}" | tr -d '[:space:]')"
printf 'Charts are ready under %s\n' "${HELM_DIR}"
printf 'Next: review git status, commit Chart.yaml/Chart.lock/charts and push.\n'
