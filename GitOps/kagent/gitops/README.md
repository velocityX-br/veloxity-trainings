# kagent GitOps

This module deploys [kagent](https://github.com/kagent-dev/kagent) through its
Helm charts while keeping the complete source tree in this repository. It is
both:

* an **Argo CD deployment source** — an AppProject, app-of-apps bootstrap, and
  environment values;
* a **fork-friendly source tree** — upstream changes are merged with Git, not
  copied by a lossy mirror script, so local commits and merge history survive.

The deployment target is the existing `kind-kagent` cluster. The central Argo
CD instance in `kind-gitops-training` manages it as the symbolic cluster
`kagent-dev`.

## Layout

```text
GitOps/kagent/
├── gitops/                         # GitOps-owned files (this directory)
│   ├── bootstrap/
│   │   ├── 000-root-app.yaml        # applied once by install.sh
│   │   └── applications/            # AppProject + child Applications
│   ├── values/dev.yaml              # environment config; no secrets
│   ├── chart-version               # chart metadata version
│   └── scripts/
├── helm/                           # kagent chart source (git subtree)
│   ├── kagent-crds/
│   └── kagent/
├── go/, python/, ui/, ...           # full kagent source for fork development
└── Makefile
```

`GitOps/kagent` is a **git subtree**, not a submodule. There is no nested
`.git` directory and no second repository credential to configure. The
upstream history is retained, so `git subtree pull` performs a normal three-way
merge with local work.

Upstream deliberately does not commit `Chart.yaml`, `Chart.lock`, or
`charts/*.tgz`; its Makefile generates them. Argo CD does not run that
Makefile. `package-charts.sh` therefore generates and **commits** those files
so the chart is directly renderable from Git.

## Applications and isolation

| Application | Source | Destination |
| --- | --- | --- |
| `kagent-root` | `gitops/bootstrap/applications` | Argo CD cluster, `argocd` |
| `kagent-crds` | `helm/kagent-crds` | `kagent-dev`, `kagent` |
| `kagent` | `helm/kagent` + `gitops/values/dev.yaml` | `kagent-dev`, `kagent` |

The root app is the only hand-applied resource. It creates the `kagent`
AppProject and the two child Applications. The AppProject:

* allows only this Git repository as a source;
* allows only the `kagent` namespace on `kagent-dev`;
* limits cluster-scoped resources to Namespace, CRD, ClusterRole, and
  ClusterRoleBinding;
* keeps the stack independent of the tenant `dev`/`staging`/`prod` projects.

`kagent-crds` has automated pruning **disabled**. Deleting a CRD cascades to
all of its custom resources, so removing a CRD must be a reviewed, manual
operation.

## Prerequisites

1. `argocd-training` is installed and the `argocd` namespace is healthy.
2. `kind-kagent` has Substrate, its PostgreSQL dependency, and the `kagent`
   namespace.
3. The destination namespace contains:

   | Secret | Required keys |
   | --- | --- |
   | `kagent-openai` | `OPENAI_API_KEY` |
   | `kagent-postgres-owner` | `ownerConnectionString` |
   | `kagent-postgres-readwrite` | `readWriteConnectionString` |

   These Secrets are **not** stored in Git. For a new cluster, create them
   from a password manager, External Secrets, Sealed Secrets, or a one-time
   `kubectl create secret` command.
4. Push this repository to the URL configured in
   `bootstrap/applications/{apps,project}.yaml` (default
   `https://github.com/velocityX-br/veloxity-trainings.git`, branch `main`).
   The child files are read raw by Argo CD, so placeholders in those files
   would be deployed literally.

For the training laptop the scripts use `/tmp/kubeconfig-kagent` and
`/tmp/kubeconfig-gitops` when present. Otherwise set `TARGET_KUBECONFIG` and
`ARGOCD_KUBECONFIG`.

## Initial installation

```bash
cd GitOps/kagent/gitops

TARGET_KUBECONFIG=/tmp/kubeconfig-kagent \
ARGOCD_KUBECONFIG=/tmp/kubeconfig-gitops \
  ./scripts/install.sh
```

The installer:

1. creates an `argocd-manager` service account on `kind-kagent` and stores its
   token in the Argo CD cluster Secret `cluster-kagent-dev`;
2. if the old hand-installed Helm release exists, removes its workloads and
   preserves/restores `kagent-openai`. For `kagent-crds`, it deletes only the
   Helm release metadata, leaving all CRDs and custom resources intact;
3. applies `kagent-root`;
4. waits for `kagent-root`, `kagent-crds`, and `kagent` to become
   `Synced/Healthy`.

The cluster token is a local-lab convenience. Production deployments should
replace `register-cluster.sh` with a least-privilege, short-lived credential
flow and protect the Argo CD Secret with the platform's secret-management
solution.

Verify and open the UI:

```bash
./scripts/verify.sh
./scripts/port-forward.sh       # http://127.0.0.1:18080
```

## Syncing upstream source changes

Run from a clean checkout of `main`:

```bash
cd GitOps/kagent/gitops
./scripts/sync-upstream.sh
```

What it does:

1. adds/uses the remote `kagent-upstream`
   (`https://github.com/kagent-dev/kagent.git`);
2. fetches `main` (override with `KAGENT_UPSTREAM_BRANCH`);
3. runs `git subtree pull --prefix=GitOps/kagent`;
4. writes the upstream `git describe` value to `gitops/chart-version`;
5. regenerates and commits `Chart.yaml`, `Chart.lock`, and vendored dependency
   archives.

It does **not** push. Review the merge and then run:

```bash
git push origin main
```

`values/dev.yaml` deliberately keeps an explicit image tag. An upstream source
sync therefore changes chart metadata but cannot silently deploy an image that
you have not built and published. After building/pushing new images, update
`tag` and, for Harness runtimes, the digest-pinned `config.harnessImages`
entries. Merge conflicts, if any, are ordinary source conflicts; local changes
are not overwritten by a generated mirror.

To track a release branch instead:

```bash
KAGENT_UPSTREAM_BRANCH=release/v1.0.x ./scripts/sync-upstream.sh
```

## Secondary development

* **Environment configuration:** edit `gitops/values/dev.yaml`.
* **Chart behavior:** edit templates under `helm/kagent/templates` or
  `helm/kagent-crds/templates`.
* **Controller/UI/runtime code:** edit the corresponding source directory
  under `GitOps/kagent`, build and push images, then update `values/dev.yaml`.
* **New GitOps-only resources:** add them under `gitops/` (or extend the
  chart). They live inside the subtree prefix but are not upstream files, so
  subtree merges preserve them.

Use short-lived feature branches in this fork repository and merge them to
`main`. Do not rely on generated `Chart.yaml` edits for source changes; edit
`Chart-template.yaml` or values instead.

## Manual recovery and day-2 operations

```bash
# Refresh/retry all Applications through the root app
kubectl --context kind-gitops-training -n argocd \
  annotate application kagent-root argocd.argoproj.io/refresh=hard --overwrite

# Re-register a recreated kind-kagent cluster (the destination name stays stable)
TARGET_KUBECONFIG=/tmp/kubeconfig-kagent \
ARGOCD_KUBECONFIG=/tmp/kubeconfig-gitops \
  ./scripts/register-cluster.sh

# Regenerate charts after changing Chart-template.yaml or dependencies
./scripts/package-charts.sh
cd ..
git add -f helm/kagent/Chart.yaml helm/kagent/Chart.lock helm/kagent/charts
git add helm/kagent-crds/Chart.yaml gitops/chart-version
cd gitops
```

If a sync fails, inspect the child Application first; the root app only reports
the health of the resources it owns:

```bash
kubectl --context kind-gitops-training -n argocd get application kagent -o yaml
kubectl --context kind-kagent -n kagent get pods
kubectl --context kind-kagent -n kagent describe pod <pod>
```
