# ai-observability (GitOps module)

Self-contained observability stack for AI agent workloads — **Jaeger + OTel
Collector + Prometheus** — as an independent Argo CD module, in the same shape
as `oauth2-proxy-training/`: one folder, one root app-of-apps, one dedicated
AppProject, its own scripts. The chart itself lives in [`chart/`](chart/)
(see its [README](chart/README.md) for the stack architecture, values and the
migration notes from the old hand-applied manifests).

## Why a separate module + project

The `argocd-training` tenant-apps ApplicationSet isolates by **environment**
(dev / staging / prod): every business app in a stage shares that stage's
AppProject. Monitoring is infrastructure, not a tenant:

* **Blast radius** — syncing, pruning or rolling the monitoring stack can
  never affect the tenant apps, and a broken tenant sync can never take the
  observability it is being debugged with down with it.
* **Access control** — the `ai-observability` AppProject is a natural RBAC
  boundary: an on-call role can own exactly this project and nothing else.
* **Branch policy** — the child Application tracks `main` directly, so the
  stack is decoupled from whatever experimental branch the tenant appset is
  currently following.

The boundary is enforced in
[`bootstrap/applications/project.yaml`](bootstrap/applications/project.yaml):
source repos locked to this repository, destinations locked to
`*-ai-observability` namespaces, same resource whitelists as the environment
projects.

> Caveat, documented rather than hidden: the `dev` environment project allows
> `dev-*`, which also matches `dev-ai-observability` — Argo CD destination
> patterns are allow-globs with no deny syntax. The convention "only this
> module's Applications deploy into `*-ai-observability`" plus project-level
> RBAC is the working boundary.

## Layout

```
ai-observability/
├── bootstrap/
│   ├── 000-root-app.yaml        # hand-applied root app (install.sh substitutes
│   │                            #   REPO_URL / REVISION / REPO_BASE_PATH)
│   └── applications/            # synced BY the root app
│       ├── project.yaml         #   AppProject ai-observability (sync-wave -1)
│       └── apps.yaml            #   Application ai-observability-dev
├── chart/                       # the Helm chart (templates + values)
└── scripts/                     # install / verify / port-forward / teardown
```

The root app points at `bootstrap/applications/`, **not** `bootstrap/`, so it
never syncs (and clobbers) its own definition — same self-clobbering guard as
the other modules.

## Quick start

Prerequisite: the base `argocd-training` cluster with Argo CD is up.

```bash
./scripts/install.sh        # apply the root app, wait for Synced/Healthy
./scripts/verify.sh         # apps, project boundary, pods, endpoints
./scripts/port-forward.sh   # :16686 Jaeger · :4318 OTLP · :9090 Prometheus
```

Point any OTLP exporter at `http://127.0.0.1:4318` (HTTP/protobuf) or
`localhost:4317` (gRPC). The `agent-chat` backend in
`veloxityX-ai-journey/agent-chat-backend` is already wired for these.

Teardown removes only this module:

```bash
./scripts/teardown.sh       # deletes root app (cascades); keeps the namespace
```

## Adding a stage

Copy the `ai-observability-dev` stanza in
`bootstrap/applications/apps.yaml`: name/label/namespace `staging` (or `prod`),
`valueFiles: values-staging.yaml` — the values files already exist in the
chart. The AppProject permits every `*-ai-observability` namespace on any
registered cluster.

## Operations notes

* **Images**: pulled anonymously from the SAP-internal docker.io mirror. A
  stale pull secret is worse than none — see the chart README's prerequisites.
* **Jaeger storage is in-memory**: traces vanish on pod restart. Fine for a
  lab; see the chart README for the badger/PVC option.
* **Config changes** go through Git: edit the chart values, push to `main`
  (and the branch your root app tracks), Argo CD rolls it out. No `kubectl
  edit` — selfHeal will revert it.
