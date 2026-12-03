#!/usr/bin/env bash
# =============================================================================
# teardown.sh — remove the Keycloak-backed auth layer, leaving the base
# argocd-training cluster intact.
#
# This deletes the Argo CD Applications (which prune Keycloak, oauth2-proxy, and
# the CoreDNS rewrite Job + its rewrite rule) and clears any imperative EDGE
# override left on argocd-cm/argocd-rbac-cm.
#
# NOTE: the NATIVE OIDC config (oidc.config / RBAC / client secret) now lives in
# the base argocd-training Helm values, NOT in this module. It is therefore part
# of the Argo CD release and is NOT removed here — that is intentional, so the
# "LOG IN VIA KEYCLOAK" config is owned by the base module. To remove it, edit
# cluster-config/argocd-values.yaml in argocd-training and re-run its install,
# or run argocd-training/scripts/teardown.sh to drop the whole cluster.
# =============================================================================
set -euo pipefail
ARGOCD_NAMESPACE="${ARGOCD_NAMESPACE:-argocd}"
KEYCLOAK_HOST="keycloak.training.local"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }

say "Deleting the root app-of-apps (prunes Keycloak + oauth2-proxy + CoreDNS rewrite)"
kubectl -n "${ARGOCD_NAMESPACE}" delete application oauth2-proxy-root-app --ignore-not-found
# Give Argo CD a moment to cascade-delete the child apps + their resources.
kubectl -n "${ARGOCD_NAMESPACE}" delete application -l training=oauth2-proxy --ignore-not-found
kubectl delete namespace keycloak --ignore-not-found

say "Removing the CoreDNS rewrite rule (in case the Job already ran)"
COREFILE="$(kubectl -n kube-system get cm coredns -o jsonpath='{.data.Corefile}' 2>/dev/null || true)"
if [ -n "${COREFILE}" ] && printf '%s' "${COREFILE}" | grep -q "rewrite name ${KEYCLOAK_HOST}"; then
  NEWFILE="$(printf '%s\n' "${COREFILE}" | grep -v "rewrite name ${KEYCLOAK_HOST}")"
  kubectl -n kube-system create configmap coredns \
    --from-literal=Corefile="${NEWFILE}" \
    --dry-run=client -o yaml \
    | kubectl -n kube-system patch cm coredns --type merge --patch-file /dev/stdin
  kubectl -n kube-system rollout restart deploy/coredns
  kubectl -n kube-system rollout status  deploy/coredns --timeout=2m 2>&1 | tail -1
else
  echo "  (no rewrite rule found — nothing to remove)"
fi
# Also drop any leftover CoreDNS 'hosts' block from the pre-rewrite approach.
COREFILE="$(kubectl -n kube-system get cm coredns -o jsonpath='{.data.Corefile}' 2>/dev/null || true)"
if [ -n "${COREFILE}" ] && printf '%s' "${COREFILE}" | grep -q "${KEYCLOAK_HOST}"; then
  NEWFILE="$(CF="${COREFILE}" python3 - <<PY
import re,os
cf = os.environ["CF"]
cf = re.sub(r'\n\s*hosts \{[^}]*${KEYCLOAK_HOST}[^}]*\}', '', cf)
print(cf)
PY
)"
  kubectl -n kube-system create configmap coredns \
    --from-literal=Corefile="${NEWFILE}" \
    --dry-run=client -o yaml \
    | kubectl -n kube-system patch cm coredns --type merge --patch-file /dev/stdin
  kubectl -n kube-system rollout restart deploy/coredns
fi

say "Clearing any imperative EDGE override on Argo CD"
# These keys are only present if ./install.sh --edge was run. Removing them lets
# the declarative native-OIDC config (base Helm values) take effect again.
kubectl -n "${ARGOCD_NAMESPACE}" patch configmap argocd-cm --type json \
  -p '[{"op":"remove","path":"/data/users.anonymous.enabled"}]' 2>/dev/null || true
kubectl -n "${ARGOCD_NAMESPACE}" patch configmap argocd-cm --type json \
  -p '[{"op":"remove","path":"/data/dex.config"}]' 2>/dev/null || true

say "Restarting argocd-server"
kubectl -n "${ARGOCD_NAMESPACE}" rollout restart deploy/argocd-server

say "Done. The base argocd-training cluster (incl. its native-OIDC values) is untouched."
echo "You can also remove '127.0.0.1 ${KEYCLOAK_HOST}' from your /etc/hosts."
echo "To remove the whole cluster: ../argocd-training/scripts/teardown.sh"
