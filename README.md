# veloxity-trainings

GitOps training modules and reusable deployment patterns. The repository contains
several independent training stacks, plus a vendored copy of
[kagent](https://github.com/kagent-dev/kagent) that is both deployable through
Argo CD and suitable for fork development.

For the module-oriented, bilingual guide, see [GitOps/README.md](GitOps/README.md).
For the complete kagent runbook, see
[GitOps/kagent/gitops/README.md](GitOps/kagent/gitops/README.md).

## Repository structure

```text
veloxity-trainings/
├── README.md                         # Repository entry point (this file)
└── GitOps/
    ├── argocd-training/              # Kind cluster, Argo CD, app-of-apps basics
    ├── oauth2-proxy-training/        # oauth2-proxy + Keycloak edge authentication
    ├── ai-observability/             # Observability stack and its GitOps bootstrap
    ├── kagent/                       # kagent source + GitOps deployment module
    │   ├── gitops/                   # Local deployment configuration (fork-owned)
    │   │   ├── bootstrap/            # Root app, AppProject, child Applications
    │   │   ├── values/dev.yaml       # Environment values; no secrets
    │   │   └── scripts/              # Install, verify, package, upstream sync
    │   ├── helm/
    │   │   ├── kagent/               # Control-plane chart rendered by Argo CD
    │   │   └── kagent-crds/          # CRDs, installed as a separate Application
    │   ├── go/                       # Controller, APIs, CLI, Go ADK/runtimes
    │   ├── python/                   # Python packages and sample agents
    │   ├── ui/                       # React/TypeScript web UI
    │   ├── proto/                    # API and runtime protocol definitions
    │   └── docs/, examples/, contrib/, scripts/
    └── samples/                      # Optional independent local sample checkouts
```

The four directories directly under `GitOps/` are tracked modules. The local
checkouts under `GitOps/samples/`, when present, have their own `.git`
directories and are not part of the root repository's tracked content.

## Is this a monorepo?

**Yes, at the training-repository level:** the GitOps modules and the kagent
source are versioned in this one repository and share its branches, reviews,
and history.

The important distinctions are:

| Area | Mechanism | Practical consequence |
| --- | --- |
| GitOps training modules | Ordinary directories in this repository | They can be changed and reviewed together. |
| `GitOps/kagent` | A **git subtree** whose upstream is `kagent-dev/kagent` | The source is present in this repository and upstream history is retained. It is **not** a submodule and has no nested `.git` directory. |
| `GitOps/kagent/gitops` | Fork-owned files inside the subtree prefix | Local deployment assets are preserved by subtree merges. |
| `GitOps/samples/*` | Separate local Git checkouts | They are not evidence of additional submodules in this repository. |

Upstream kagent is itself a polyglot monorepo: its Go services, Python
packages, UI, protocol definitions, Helm charts, and documentation live in one
upstream repository. This training repository vendors that monorepo as a
subtree rather than maintaining a lossy copy of selected files.

## How kagent is deployed

The lab uses two Kind clusters:

- `kind-gitops-training` runs the central Argo CD instance installed by
  `argocd-training`.
- `kind-kagent` runs the kagent control plane and agent runtimes. It is
  registered in Argo CD under the stable symbolic name `kagent-dev`. Before
  bootstrap, this cluster must already have Substrate, PostgreSQL, and the
  required namespace Secrets.

The deployment path is:

```text
GitOps/kagent/gitops/bootstrap/000-root-app.yaml
                    │ applied once by install.sh
                    ▼
              kagent-root (app-of-apps)
                    │
          ┌─────────┴──────────┐
          ▼                    ▼
   AppProject/kagent     child Applications
                               │
                    ┌──────────┴───────────┐
                    ▼                      ▼
              kagent-crds                kagent
        helm/kagent-crds          helm/kagent
                                  + gitops/values/dev.yaml
                    └──────────┬───────────┘
                               ▼
                  kagent-dev / namespace kagent
```

`kagent-root` is the only manifest applied by hand. It creates the isolated
`kagent` AppProject and the two child Applications. The AppProject restricts
deployment to this Git repository, the `kagent-dev` cluster, and the `kagent`
namespace.

The `kagent` Application uses Argo CD multi-source support: one source is the
vendored Helm chart and the other supplies `values/dev.yaml` through
`$values`. Environment values and Secrets stay separate from upstream chart
source. The required OpenAI and PostgreSQL Secrets must already exist in the
destination namespace; their values are not committed to Git.

After the initial bootstrap, Argo CD reconciles changes pushed to the tracked
branch. Automated pruning is enabled for the control plane, but deliberately
disabled for `kagent-crds`: deleting a CRD would also delete its custom
resources and therefore requires manual review.

```bash
cd GitOps/kagent/gitops
./scripts/install.sh       # register cluster, migrate legacy Helm if needed, bootstrap
./scripts/verify.sh        # check Applications, workloads, CRs, and Secret names
./scripts/port-forward.sh  # UI at http://127.0.0.1:18080
```

## How kagent synchronizes from upstream

Upstream synchronization is **manual and Git-based**. There is no scheduled
workflow in this repository that continuously mirrors upstream.

```bash
cd GitOps/kagent/gitops
./scripts/sync-upstream.sh
```

The script:

1. requires a clean checkout of `main`;
2. adds or validates the `kagent-upstream` remote
   (`https://github.com/kagent-dev/kagent.git`);
3. fetches upstream `main` (override with `KAGENT_UPSTREAM_BRANCH`);
4. runs `git subtree pull --prefix=GitOps/kagent`;
5. records the upstream version in `gitops/chart-version`;
6. regenerates and commits `Chart.yaml`, `Chart.lock`, and vendored Helm
   dependency archives; and
7. leaves the result local for review — it **does not push**.

The subtree operation is a real three-way Git merge, so local changes are not
overwritten by a mirror script. If upstream and the fork edit the same lines,
the result is an ordinary merge conflict. Local files under `gitops/` remain
part of this repository across syncs.

The generated Helm files must be committed because Argo CD renders charts
directly from Git and does not run the upstream Makefile. Do not maintain those
generated files by hand; change `Chart-template.yaml`, chart templates, or
values and run `package-charts.sh` instead.

Finally, review the merge and publish it:

```bash
git log --oneline --decorate -5
git push origin main
```

There are therefore two distinct kinds of "sync":

- **Source sync:** a maintainer runs `sync-upstream.sh` to merge upstream
  source into this repository.
- **Deployment sync:** after changes are pushed, Argo CD reconciles the desired
  state from Git into `kind-kagent`.

An upstream source sync does not silently change the running images.
`gitops/values/dev.yaml` pins the image tag and Harness image digests. Build and
publish new images, update those values, review the diff, and push before
expecting the new source to run.
