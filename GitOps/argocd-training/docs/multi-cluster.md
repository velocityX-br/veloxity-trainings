# Multi-cluster architecture — Remark / 架构说明

## TL;DR

The training runs on **one** kind cluster, but the manifests are written for the
**multi-cluster production** case. Switching between the two is a **data**
change (how clusters are registered and labelled), never a change to the
ApplicationSet, the Helm chart, or the root app.

> 本地只用一个 kind 集群；但 ApplicationSet、Helm chart、root app 全部按
> **生产多集群** 的方式编写。本地 ↔ 生产的差别仅在于**集群如何注册与打标签**
> （数据层面），清单本身一行都不用改。

---

## The one mechanism: label-driven matrix

`argocd-training/appsets/podinfo.yaml` uses a **matrix generator** per stage:

```
dev     = list[stage=dev]     × clusters{ training=true, stage-dev=true     }
staging = list[stage=staging] × clusters{ training=true, stage-staging=true }
prod    = list[stage=prod]    × clusters{ training=true, stage-prod=true     }
```

Each `clusters` generator selects destination clusters **by label on their Argo
CD cluster Secret**. The template then:

- reads `git_url` / `revision` / `repo_base_path` from the cluster's
  **annotations** (data-driven source), and
- deploys the in-repo Helm chart `apps/podinfo-chart` with
  `values-<stage>.yaml`, into namespace `podinfo-<stage>`, on that cluster's
  **own API server** (`{{.server}}`).

Because the destination is the selected cluster's API server, **isolation is
whatever the cluster topology gives you**.

---

## Local topology (what the scripts run)

One cluster, registered once with **all three** stage labels:

```
Secret in-cluster
  labels: training=true, stage-dev=true, stage-staging=true, stage-prod=true
  server: https://kubernetes.default.svc
```

All three matrices match this single cluster, so you get three Applications on
one cluster, isolated by namespace (`podinfo-dev`, `podinfo-staging`,
`podinfo-prod`). This is `scripts/register-clusters.sh` with `MODE=local`
(the default, run automatically by `install.sh`).

```
                 ┌───────────────────────────────┐
   Argo CD  ───▶ │  single kind cluster          │
   (matrix)      │  ns podinfo-dev     (1 replica)│
                 │  ns podinfo-staging (2 replicas)│
                 │  ns podinfo-prod    (3 replicas)│
                 └───────────────────────────────┘
```

## Production topology (same manifests)

Three separate clusters, each registered with **exactly one** stage label:

```
Secret cluster-dev      labels: training=true, stage-dev=true      server: https://dev-api...
Secret cluster-staging  labels: training=true, stage-staging=true  server: https://staging-api...
Secret cluster-prod     labels: training=true, stage-prod=true     server: https://prod-api...
```

Each matrix now matches exactly one cluster, so every stage lands on its **own
isolated cluster**. This is `register-clusters.sh` with `MODE=prod`:

```bash
MGMT_CONTEXT=<argocd-cluster-context> \
STAGE_CONTEXTS="dev=<ctx-dev> staging=<ctx-staging> prod=<ctx-prod>" \
MODE=prod ./scripts/register-clusters.sh
```

```
                 ┌──────────────┐   ┌──────────────┐   ┌──────────────┐
   Argo CD  ───▶ │ dev cluster  │   │ staging clstr│   │ prod cluster │
   (matrix)      │ podinfo-dev  │   │ podinfo-stg  │   │ podinfo-prod │
                 └──────────────┘   └──────────────┘   └──────────────┘
```

Kind reference configs for a 4-cluster local rehearsal of the production shape
live in `cluster-config/prod-reference/`. Note: running four kind clusters is
resource-heavy on a laptop — the single-cluster default is recommended for
teaching, and `prod-reference/` exists to show the shape, not as the everyday
path.

---

## Why this mirrors the source GitOps repo

In the source repo (`sidevops-live-sni-gitops/argocd/appsets/*.yaml`) every
ApplicationSet uses the same **matrix = list × clusters** pattern, selects
clusters by labels like `usecase` / `istio-ready`, and reads per-cluster data
from `{{metadata.annotations.git_url}}` / `{{metadata.labels.revision}}`. One
generic ApplicationSet fans a service out across many Gardener shoots. This
training reproduces exactly that mechanism at laptop scale, and the production
mode is the real thing with isolated clusters.

| Concept | Source repo | This training |
|---|---|---|
| Fan-out | matrix (list × clusters) | matrix (list × clusters) |
| Where to deploy | cluster label selector (`usecase`, `istio-ready`) | cluster label selector (`stage-*`) |
| Source coordinates | cluster annotations/labels | cluster annotations (`git_url`, `revision`, `repo_base_path`) |
| Workload format | Helm charts under `helm_charts/` | Helm chart `apps/podinfo-chart` |
| Bootstrap | `000-root-app` → `appsets/` | `000-root-app` → `appsets/` |
| Sync policy | prune + selfHeal, SSA, retry/backoff | prune + selfHeal, SSA, retry/backoff |
