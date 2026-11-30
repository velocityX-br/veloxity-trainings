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
| **Stage label** | `metadata.labels.stage-<env>: "true"` plus `training: "true"` | Selects which matrix(es) target this cluster. One label per cluster = isolation. |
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
    stage-prod: "true"                         # one stage label -> isolation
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
  kubectl -n argocd label   secret cluster-prod training=true stage-prod=true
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
