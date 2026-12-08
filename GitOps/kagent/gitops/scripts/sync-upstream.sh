#!/usr/bin/env bash
# =============================================================================
# sync-upstream.sh — merge kagent-dev/kagent into the vendored source tree.
#
# Layout:
#   GitOps/kagent/                 git subtree of the kagent source repository
#   GitOps/kagent/gitops/          local GitOps-only files (inside the prefix,
#                                  preserved by git subtree merge)
#
# The subtree merge is a real Git merge. Local source changes and chart template
# customizations remain in history and surface as normal merge conflicts when
# upstream touches the same lines; there is no lossy "download and overwrite".
#
# After merging, the script regenerates the ignored-by-upstream Helm artifacts
# and commits them. It never pushes automatically.
#
# Usage (from any directory inside the GitOps repository):
#   ./gitops/scripts/sync-upstream.sh
#   KAGENT_UPSTREAM_BRANCH=release/v1.0.x ./gitops/scripts/sync-upstream.sh
# =============================================================================
set -euo pipefail

UPSTREAM_REMOTE="${KAGENT_UPSTREAM_REMOTE:-kagent-upstream}"
UPSTREAM_URL="${KAGENT_UPSTREAM_URL:-https://github.com/kagent-dev/kagent.git}"
UPSTREAM_BRANCH="${KAGENT_UPSTREAM_BRANCH:-main}"
TARGET_BRANCH="${KAGENT_TARGET_BRANCH:-main}"
PREFIX="GitOps/kagent"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GITOPS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
REPO_ROOT="$(git -C "${SCRIPT_DIR}" rev-parse --show-toplevel)"

say() { printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

cd "${REPO_ROOT}"

CURRENT_BRANCH="$(git branch --show-current)"
[ "${CURRENT_BRANCH}" = "${TARGET_BRANCH}" ] || \
  die "checkout ${TARGET_BRANCH} first (currently on ${CURRENT_BRANCH}); override with KAGENT_TARGET_BRANCH"

git diff --quiet || die "unstaged tracked changes exist; commit or stash them first"
git diff --cached --quiet || die "staged changes exist; commit or stash them first"
if [ -n "$(git status --porcelain --untracked-files=all -- "${PREFIX}")" ]; then
  die "untracked files exist under ${PREFIX}; commit, move, or remove them first"
fi

if git remote get-url "${UPSTREAM_REMOTE}" >/dev/null 2>&1; then
  ACTUAL_URL="$(git remote get-url "${UPSTREAM_REMOTE}")"
  [ "${ACTUAL_URL}" = "${UPSTREAM_URL}" ] || \
    die "remote ${UPSTREAM_REMOTE} points to ${ACTUAL_URL}; expected ${UPSTREAM_URL}"
else
  say "Adding upstream remote ${UPSTREAM_REMOTE} (${UPSTREAM_URL})"
  git remote add "${UPSTREAM_REMOTE}" "${UPSTREAM_URL}"
fi

say "Fetching ${UPSTREAM_REMOTE}/${UPSTREAM_BRANCH}"
git fetch --tags "${UPSTREAM_REMOTE}" "${UPSTREAM_BRANCH}"

say "Merging upstream into ${PREFIX}"
git subtree pull \
  --prefix="${PREFIX}" \
  "${UPSTREAM_REMOTE}" "${UPSTREAM_BRANCH}" \
  -m "chore(kagent): sync upstream ${UPSTREAM_BRANCH}"

UPSTREAM_VERSION="$(git describe --tags --always "${UPSTREAM_REMOTE}/${UPSTREAM_BRANCH}" | sed 's/^v//')"
printf '%s\n' "${UPSTREAM_VERSION}" > "${GITOPS_DIR}/chart-version"

say "Regenerating chart artifacts for ${UPSTREAM_VERSION}"
KAGENT_CHART_VERSION="${UPSTREAM_VERSION}" "${SCRIPT_DIR}/package-charts.sh"

say "Staging generated charts"
git add -- "${GITOPS_DIR}/chart-version"
git add -f -- \
  "${GITOPS_DIR}/../helm/kagent-crds/Chart.yaml" \
  "${GITOPS_DIR}/../helm/kagent/Chart.yaml" \
  "${GITOPS_DIR}/../helm/kagent/Chart.lock" \
  "${GITOPS_DIR}/../helm/kagent/charts"

if git diff --cached --quiet; then
  say "No generated chart changes to commit"
else
  git commit -m "chore(kagent): regenerate Helm charts for ${UPSTREAM_VERSION}"
fi

say "Upstream sync complete"
cat <<EOF

Review the merge and generated chart changes, then publish them:

  git log --oneline --decorate -5
  git push origin ${TARGET_BRANCH}

Important: values/dev.yaml keeps its explicit image tag. Build/push images and
update that tag (or digest) before expecting the new source to run.
EOF
