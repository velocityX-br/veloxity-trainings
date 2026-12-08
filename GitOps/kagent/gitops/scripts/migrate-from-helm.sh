#!/usr/bin/env bash
# =============================================================================
# migrate-from-helm.sh — one-time adoption of an existing imperative kagent
# installation by Argo CD.
#
# What it does:
#   1. Backs up the kagent-openai Secret in memory (it belongs to the old Helm
#      release because the old values put apiKey inline).
#   2. Uninstalls the old `kagent` Helm release, removing its workloads while
#      leaving the namespace, PostgreSQL, Agents and other CRs in place.
#   3. Restores kagent-openai so the GitOps-managed chart can reference it
#      without putting the API key in Git.
#   4. Deletes only the `kagent-crds` Helm release metadata. The CRDs and every
#      custom resource remain installed and are adopted by the kagent-crds
#      Argo CD Application.
#
# The script is safe to rerun. It does nothing to a cluster without the legacy
# Helm releases.
#
# Usage:
#   TARGET_KUBECONFIG=/tmp/kubeconfig-kagent ./migrate-from-helm.sh
# =============================================================================
set -euo pipefail

TARGET_CONTEXT="${TARGET_CONTEXT:-kind-kagent}"
TARGET_KUBECONFIG="${TARGET_KUBECONFIG:-}"
KAGENT_NAMESPACE="${KAGENT_NAMESPACE:-kagent}"
LEGACY_CRDS_RELEASE="${LEGACY_CRDS_RELEASE:-kagent-crds}"

for cmd in kubectl helm jq; do
  command -v "$cmd" >/dev/null 2>&1 || {
    echo "ERROR: required command '$cmd' is not installed" >&2
    exit 1
  }
done

if [ -z "${TARGET_KUBECONFIG}" ] && [ -f /tmp/kubeconfig-kagent ]; then
  TARGET_KUBECONFIG=/tmp/kubeconfig-kagent
fi

TARGET_KUBECTL=(kubectl)
[ -n "${TARGET_KUBECONFIG}" ] && TARGET_KUBECTL+=(--kubeconfig "${TARGET_KUBECONFIG}")
TARGET_KUBECTL+=(--context "${TARGET_CONTEXT}")

run_helm() {
  if [ -n "${TARGET_KUBECONFIG}" ]; then
    helm --kubeconfig "${TARGET_KUBECONFIG}" --kube-context "${TARGET_CONTEXT}" "$@"
  else
    helm --kube-context "${TARGET_CONTEXT}" "$@"
  fi
}

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

"${TARGET_KUBECTL[@]}" get --raw=/readyz >/dev/null

BACKUP_SECRET_JSON=""
if "${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" get secret kagent-openai >/dev/null 2>&1; then
  say "Backing up kagent-openai (the key is not printed)"
  BACKUP_SECRET_JSON="$("${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" get secret kagent-openai -o json \
    | jq -c '{
        apiVersion: "v1",
        kind: "Secret",
        metadata: {
          name: .metadata.name,
          namespace: .metadata.namespace,
          labels: {"app.kubernetes.io/part-of": "kagent"}
        },
        type: (.type // "Opaque"),
        data: .data
      }')"
fi

if run_helm status kagent --namespace "${KAGENT_NAMESPACE}" >/dev/null 2>&1; then
  say "Uninstalling legacy Helm release kagent/${KAGENT_NAMESPACE}"
  echo "    PostgreSQL, Substrate and kagent custom resources are not removed."
  run_helm uninstall kagent --namespace "${KAGENT_NAMESPACE}" --timeout 5m
else
  say "Legacy Helm release kagent/${KAGENT_NAMESPACE} is not present"
fi

if [ -n "${BACKUP_SECRET_JSON}" ] && \
   ! "${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" get secret kagent-openai >/dev/null 2>&1; then
  say "Restoring kagent-openai"
  printf '%s' "${BACKUP_SECRET_JSON}" | "${TARGET_KUBECTL[@]}" apply -f - >/dev/null
fi

# Helm release metadata lives in Secrets. Deleting it does not delete the CRDs
# or custom resources, unlike `helm uninstall kagent-crds`.
LEGACY_SECRETS="$("${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" get secret -o name 2>/dev/null \
  | grep -E "^secret/sh\\.helm\\.release\\.v1\\.${LEGACY_CRDS_RELEASE}\\.[0-9]+$" || true)"
if [ -n "${LEGACY_SECRETS}" ]; then
  say "Orphaning legacy ${LEGACY_CRDS_RELEASE} CRDs (release metadata only)"
  # Word splitting is intentional: kubectl accepts multiple resource names.
  "${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" delete ${LEGACY_SECRETS}
fi

CRD_COUNT="$("${TARGET_KUBECTL[@]}" get crd -o name 2>/dev/null | grep -c 'kagent.dev' || true)"
printf '\nLegacy Helm migration complete. kagent CRDs still installed: %s\n' "${CRD_COUNT}"
"${TARGET_KUBECTL[@]}" -n "${KAGENT_NAMESPACE}" get secret kagent-openai \
  kagent-postgres-owner kagent-postgres-readwrite \
  -o custom-columns=NAME:.metadata.name,TYPE:.type --no-headers 2>/dev/null \
  | sed 's/^/  /'
