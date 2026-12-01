# Multi-tenant / multi-cluster architecture — Remark / 架构说明

## TL;DR

The training runs on **one** kind cluster, but the manifests are written for the
**multi-tenant, multi-app, multi-cluster production** case. One generic
ApplicationSet discovers every app from Git and fans it out, per stage, onto the
clusters that opted in — selected purely by **labels** on the cluster Secret.
Switching between laptop and production is a **data** change (how clusters are
registered and labelled), never a change to the ApplicationSet, the Helm charts,
the AppProjects, or the root app.

> 本地只用一个 kind 集群；但 ApplicationSet、Helm charts、AppProject、root app
> 全部按 **生产多租户 / 多应用 / 多集群** 的方式编写。本地 ↔ 生产的差别仅在于
> **集群如何注册与打标签**（数据层面），清单本身一行都不用改。

---

## The dimensions

| Dimension | Carried by | Example |
|---|---|---|
| **Tenant** | `apps/<tenant>/…` + cluster label `tenant-<tenant>` + AppProject `tenant-<tenant>` | `tenant-a`, `tenant-b` |
| **App** | `apps/<tenant>/<app>-chart` (a Helm chart) | `podinfo`, `frontend` |
| **Stage** | `apps/<tenant>/<app>-chart/envs/<stage>.json` + `values-<stage>.yaml` + cluster label `stage-<stage>` | `dev`, `staging`, `prod` |
| **Where it runs** | cluster Secret labels (the intersection of the above) | in-cluster / dev / prod clusters |

`tenant-b/frontend` ships only `dev.json` + `prod.json` (no staging) — this is
how an app opts in per stage. Add a chart + an `envs/<stage>.json` and it is
deployed automatically; **the ApplicationSet never changes.**

---

## The one mechanism: Git-discovery × label-driven matrix

`argocd-training/appsets/apps.yaml` uses a **matrix generator**:

```
units   = git files[ apps/*/*/envs/*.json ]   (one {tenant,app,stage} per file)
targets = clusters{ training=true, tenant-<tenant>=true, stage-<stage>=true }
result  = units × targets
```

The first generator **discovers** every deployable unit from Git. The second
selects destination clusters **by label on their Argo CD cluster Secret**, and
the selector is templated from the unit's own `tenant` / `stage`. A cluster only
receives a unit if it opted in to **both** that tenant **and** that stage — that
label intersection is the multi-tenancy **placement** boundary.

The template then:

- sets `project: tenant-<tenant>` so the **AppProject** (`appsets/projects.yaml`)
  enforces the **isolation** boundary (allowed repo, allowed destination
  namespaces `tenant-<tenant>-*`), and
- reads `git_url` / `revision` / `repo_base_path` from the selected cluster's
  **annotations** (data-driven source), and
- deploys `apps/<tenant>/<app>-chart` with `values-<stage>.yaml`, into namespace
  `<tenant>-<app>-<stage>`, on that cluster's **own API server** (`{{.server}}`).

---

## Local topology (what the scripts run)

One cluster, registered once with **all tenants + all stages**:

```
Secret in-cluster
  labels: training=true,
          tenant-tenant-a=true, tenant-tenant-b=true,
          stage-dev=true, stage-staging=true, stage-prod=true
  server: https://kubernetes.default.svc
```

Every discovered unit matches this single cluster, so you get one Application
per unit on one cluster, isolated by namespace. This is
`scripts/register-clusters.sh` with `MODE=local` (the default, run automatically
by `install.sh`).

```
                 ┌──────────────────────────────────────────┐
   Argo CD  ───▶ │  single kind cluster                     │
   (matrix)      │  ns tenant-a-podinfo-dev      (1 replica) │
                 │  ns tenant-a-podinfo-staging  (2 replicas)│
                 │  ns tenant-a-podinfo-prod     (3 replicas)│
                 │  ns tenant-b-frontend-dev     (1 replica) │
                 │  ns tenant-b-frontend-prod    (3 replicas)│
                 └──────────────────────────────────────────┘
```

## Production topology (same manifests)

Separate clusters, each registered with only the tenant(s)/stage(s) it hosts:

```
Secret cluster-dev      labels: training=true, tenant-tenant-a=true, tenant-tenant-b=true, stage-dev=true
Secret cluster-staging  labels: training=true, tenant-tenant-a=true,                       stage-staging=true
Secret cluster-prod     labels: training=true, tenant-tenant-a=true, tenant-tenant-b=true, stage-prod=true
```

Each unit now matches only the clusters whose tenant **and** stage labels it
needs, so every unit lands on its **own isolated cluster**. This is
`register-clusters.sh` with `MODE=prod`:

```bash
MGMT_CONTEXT=<argocd-cluster-context> \
STAGE_CONTEXTS="dev=<ctx-dev> staging=<ctx-staging> prod=<ctx-prod>" \
STAGE_TENANTS="staging=tenant-a" \
MODE=prod ./scripts/register-clusters.sh
```

`STAGE_TENANTS` overrides which tenants a given stage's cluster hosts (default:
all tenants). Above, the staging cluster hosts only `tenant-a` — matching the
fact that `tenant-b/frontend` has no staging.

```
                 ┌──────────────┐   ┌──────────────┐   ┌──────────────┐
   Argo CD  ───▶ │ dev cluster  │   │ staging clstr│   │ prod cluster │
   (matrix)      │ a-podinfo-dev│   │ a-podinfo-stg│   │ a-podinfo-prd│
                 │ b-frontend-dv│   │ (tenant-a    │   │ b-frontend-pd│
                 │              │   │   only)      │   │              │
                 └──────────────┘   └──────────────┘   └──────────────┘
```

The single-cluster default is recommended for teaching. `MODE=prod` is for real
external clusters — see **[Connecting production clusters](#connecting-production-clusters)**
below for exactly what to configure (including Gardener shoots).

---

## Connecting production clusters

In production the three "clusters" are real Kubernetes clusters — e.g. Gardener
**shoot** clusters, EKS/GKE/AKS, or any cluster with a reachable API server.
Nothing in the ApplicationSet, the Helm chart, or the root app changes. You only
create one Argo CD **cluster Secret** per environment. Each Secret needs five
pieces of information:

| Field | Where it goes | What it is |
|---|---|---|
| **API server URL** | `stringData.server` | The cluster's API endpoint, reachable from the Argo CD pods, e.g. `https://api.<shoot>.<project>.shoot.<region>.<domain>` |
| **CA bundle** | `config.tlsClientConfig.caData` (base64) | The cluster API server's CA, so Argo CD can verify TLS. Use `tlsClientConfig.insecure: true` only for throwaway labs. |
| **Credential** | `config.bearerToken` (or `execProviderConfig`) | How Argo CD authenticates — a ServiceAccount token, or a short-lived token from an exec credential plugin. |
| **Stage + tenant labels** | `metadata.labels` `stage-<env>: "true"`, `tenant-<tenant>: "true"`, plus `training: "true"` | Selects which unit(s) target this cluster. The stage×tenant label intersection = placement + isolation. |
| **Source data** | `metadata.annotations` `git_url` / `revision` / `repo_base_path` | Data-driven source coordinates the template reads. |

Minimal shape of a production cluster Secret:

```yaml
apiVersion: v1
kind: Secret
metadata:
  name: cluster-prod
  namespace: argocd
  labels:
    argocd.argoproj.io/secret-type: cluster   # required: marks this as a cluster
    training: "true"
    stage-prod: "true"                         # which stage this cluster hosts
    tenant-tenant-a: "true"                    # which tenant(s) this cluster hosts
    tenant-tenant-b: "true"
  annotations:
    git_url: "https://github.com/<you>/veloxity-trainings.git"
    revision: "main"
    repo_base_path: "GitOps/"
type: Opaque
stringData:
  name: prod
  server: "https://api.<shoot>.<project>.shoot.<region>.<domain>"
  config: |
    {
      "bearerToken": "<serviceaccount-token>",
      "tlsClientConfig": { "insecure": false, "caData": "<base64-CA>" }
    }
```

### How to obtain each value

`scripts/register-clusters.sh MODE=prod` automates the common case (it creates an
`argocd-manager` ServiceAccount + `cluster-admin` binding + token in each target
cluster, reads the CA from the token Secret, and derives `server` from your
kubeconfig context). Equivalent manual / CLI paths:

- **With the Argo CD CLI** (simplest when you already have a kubeconfig context):
  ```bash
  argocd cluster add <kube-context> --name prod
  # then label/annotate the generated Secret:
  kubectl -n argocd label   secret cluster-prod training=true stage-prod=true tenant-tenant-a=true tenant-tenant-b=true
  kubectl -n argocd annotate secret cluster-prod \
    git_url=<repo> revision=main repo_base_path=GitOps/
  ```
- **Credential** — prefer a dedicated ServiceAccount token over a human
  kubeconfig. Grant least privilege where possible (Argo CD needs to manage the
  `podinfo-<stage>` namespace and its resources, not necessarily `cluster-admin`).
- **CA + server** — copy from the target cluster's kubeconfig
  (`.clusters[].cluster.certificate-authority-data` and `.server`).

### Gardener shoot specifics

- **Get a kubeconfig** via the Gardener dashboard or `gardenctl`
  (`gardenctl target --garden <garden> --project <project> --shoot <shoot>` then
  `gardenctl kubectl-env`). Shoot admin kubeconfigs are **short-lived**, so do
  not paste one into a long-lived Secret — instead create an in-shoot
  ServiceAccount token (as `register-clusters.sh` does) or use an
  `execProviderConfig` that mints tokens on demand.
- **`server`** is the shoot's external API endpoint from its kubeconfig
  (`https://api.<shoot>.<project>...`). Confirm the Argo CD cluster has network
  reachability to it (in the source repo this is why Argo CD runs on a
  management cluster with the right egress).
- **`caData`** is the shoot API server CA from the kubeconfig
  (`certificate-authority-data`).
- **Rotation** — projected/short-lived tokens rotate automatically; the CA and
  any statically configured issuer keys have a separate lifecycle. A working
  token refresh does not imply the CA is current. Re-check cluster registration
  when diagnosing API access (this matches the source repo's guidance in
  `docs/argocd-management.md`).

> The source repo authenticates cross-cluster using the managing Argo CD
> controller/server identities plus a projected ServiceAccount token read
> through an exec credential provider — the production-grade version of the
> token approach the training script uses.


---

## Why this mirrors the source GitOps repo

In the source repo (`sidevops-live-sni-gitops/argocd/appsets/*.yaml`) every
ApplicationSet uses the same **matrix = (generator) × clusters** pattern, selects
clusters by labels like `usecase` / `istio-ready`, and reads per-cluster data
from `{{metadata.annotations.git_url}}` / `{{metadata.labels.revision}}`. One
generic ApplicationSet fans services out across many Gardener shoots, with
per-tenant `AppProject`s enforcing isolation. This training reproduces exactly
that mechanism at laptop scale: Git-discovered apps, per-tenant projects, and a
production mode with isolated clusters.

| Concept | Source repo | This training |
|---|---|---|
| Fan-out | matrix (list × clusters) | matrix (**git files** × clusters) |
| App discovery | charts under `helm_charts/` | `git files` over `apps/*/*/envs/*.json` (zero-touch) |
| Where to deploy | cluster label selector (`usecase`, `istio-ready`) | cluster label selector (`tenant-*`, `stage-*`) |
| Tenant isolation | per-tenant `AppProject` | per-tenant `AppProject` (`tenant-a` / `tenant-b`) |
| Source coordinates | cluster annotations/labels | cluster annotations (`git_url`, `revision`, `repo_base_path`) |
| Workload format | Helm charts under `helm_charts/` | Helm charts `apps/<tenant>/<app>-chart` |
| Bootstrap | `000-root-app` → `appsets/` | `000-root-app` → `appsets/` (projects + ApplicationSet) |
| Sync policy | prune + selfHeal, SSA, retry/backoff | prune + selfHeal, SSA, retry/backoff |
