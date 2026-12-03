# Authentication architecture — Remark / 架构说明

This module demonstrates **two ways** to put Keycloak-backed OIDC login in front
of Argo CD. Both reuse the *same* self-hosted Keycloak realm (`argocd`) and the
*same* users/groups; they differ in **where** authentication happens.

| | Pattern A — edge auth | Pattern B — native OIDC |
| --- | --- | --- |
| Who authenticates | **oauth2-proxy** at the edge | **Argo CD itself** (its own OIDC client) |
| Argo CD sees you as | anonymous (trusts the proxy) | a real, named user with `groups` |
| Entry URL | `:4180` (the proxy) | `:8081` (Argo CD's own UI) |
| RBAC basis | one default role for all who pass | per-group (`g, argocd-admins, role:admin`) |
| CLI SSO | no | yes (`argocd login --sso`) |
| Protects other apps | yes, uniformly | no (Argo CD only) |
| Install | `./scripts/install.sh` | `./scripts/install.sh --native` |

> 本模块展示把 Keycloak OIDC 登录放到 Argo CD 前面的**两种方式**，共用同一个
> Keycloak realm 和同一批 users/groups，区别在于**认证发生在哪里**：边缘模式由
> oauth2-proxy 代理认证，Argo CD 把请求当匿名；原生模式由 Argo CD 自己做 OIDC,
> 看到真实用户与 `groups`，按组映射角色并支持 CLI SSO。

---

## Pattern A — edge auth login flow (sequence)

Authentication is solved **once, at the edge**, by oauth2-proxy. Argo CD holds
no user accounts for this flow — it trusts that any request reaching it has
already passed the proxy, and governs *what* it may do with RBAC. Swapping the
IdP (Keycloak → Entra ID → Okta → Google) is a **values change** in
`apps/oauth2-proxy/values.yaml`; nothing about Argo CD changes.

```
 Browser                 oauth2-proxy             Keycloak                 argocd-server
   │                        (:4180)        keycloak.training.local:8180         (:80)
   │  GET /  (no session)     │                        │                        │
   ├─────────────────────────▶                        │                        │
   │  302 → Keycloak /auth    │                        │                        │
   ◀─────────────────────────┤                        │                        │
   │  GET /auth (login page)  │                        │                        │
   ├──────────────────────────────────────────────────▶                        │
   │  login as alice/bob      │                        │                        │
   ├──────────────────────────────────────────────────▶                        │
   │  302 → :4180/oauth2/callback?code=…               │                        │
   ◀──────────────────────────────────────────────────┤                        │
   │  GET /oauth2/callback    │                        │                        │
   ├─────────────────────────▶   (server-side)         │                        │
   │                          │  redeem code → tokens  │                        │
   │                          ├───────────────────────▶│  (same issuer host)    │
   │                          │  id_token + groups     │                        │
   │                          ◀───────────────────────┤                        │
   │                          │  check allowed_groups  │                        │
   │  302 → / + Set-Cookie    │                        │                        │
   ◀─────────────────────────┤                        │                        │
   │  GET /  (with session)   │                        │                        │
   ├─────────────────────────▶   proxy through ────────────────────────────────▶
   │  Argo CD UI              │                        │   anonymous + RBAC     │
   ◀───────────────────────────────────────────────────────────────────────────┤
```

> 边缘模式：认证只在边缘解决一次，Argo CD 信任"已过代理"的请求，用 RBAC 决定能做
> 什么。换 IdP 只改 oauth2-proxy 的 values。

---

## Pattern B — native OIDC login flow (sequence)

Argo CD runs its **own** OIDC client (`argocd`). The login page shows a "LOG IN
VIA KEYCLOAK" button; after login Argo CD mints its own session token carrying
your real identity and `groups`, and RBAC maps the group to a role.

```
 Browser                              Argo CD (:8081)             Keycloak
   │                                     argocd-server       keycloak.training.local:8180
   │  open UI, click "LOG IN VIA KEYCLOAK" │                        │
   ├────────────────────────────────────▶ │                        │
   │  303 → Keycloak /auth?client_id=argocd│                        │
   ◀────────────────────────────────────┤ │                        │
   │  login page + submit alice/bob        │                        │
   ├──────────────────────────────────────────────────────────────▶│
   │  302 → :8081/auth/callback?code=…     │                        │
   ◀──────────────────────────────────────────────────────────────┤│
   │  GET /auth/callback                   │                        │
   ├────────────────────────────────────▶ │  (server-side)         │
   │                                       │  redeem code → tokens  │
   │                                       ├───────────────────────▶│  (same issuer host)
   │                                       │  id_token (sub,groups) │
   │                                       ◀───────────────────────┤│
   │                                       │  map groups → role     │
   │  303 → / + Set-Cookie argocd.token    │                        │
   ◀────────────────────────────────────┤ │                        │
   │  Argo CD UI as alice (role:admin)     │                        │
   ◀────────────────────────────────────┤ │                        │
```

> 原生模式：Argo CD 自己做 OIDC，点按钮跳 Keycloak，回调后服务端换 token 并签发含
> 真实身份与 `groups` 的会话,RBAC 按组映射角色。

---

## The shared subtlety: one issuer, reachable on both sides

Both patterns hit the same requirement: the token's `issuer` must be **one URL
that resolves identically** from the browser (which logs in) and from in-cluster
clients (the proxy or argocd-server, which fetch discovery/JWKS and verify the
`issuer` claim).

`localhost` can't do this — inside a Pod `localhost` is the Pod itself, and the
port-forward port means nothing in-cluster. So the issuer is a real hostname,
**`http://keycloak.training.local:8180`**, made resolvable on both sides:

- **Browser:** `/etc/hosts` → `127.0.0.1 keycloak.training.local`; the
  port-forward binds `:8180` to Keycloak.
- **In-cluster:** `install.sh` adds a **CoreDNS `hosts` entry** mapping the host
  → the Keycloak Service ClusterIP, and the Service listens on `:8180`
  (`apps/keycloak/values.yaml`), so the *same* `host:port` works from any Pod.

This is the laptop equivalent of production's "Keycloak behind an Ingress at one
hostname that both users and in-cluster services resolve". It is the single most
common cause of *"OIDC works in the browser but the server gets `issuer did not
match`"*.

> issuer 必须是一个两边都能解析的 URL。`localhost` 做不到(pod 里的 localhost 是
> 自己)。所以用真实主机名 `keycloak.training.local:8180`:浏览器靠 `/etc/hosts`
> 解析,集群内靠 CoreDNS hosts 条目解析,且 Service 直接监听 `:8180`。等价于生产里
> Keycloak 挂在 Ingress 同一域名下。

---

## The dimensions

| Dimension | Carried by | Example |
| --- | --- | --- |
| **Who you are** | Keycloak realm `argocd` (users + groups), imported from Git | `alice`∈`argocd-admins`, `bob`∈`argocd-developers` |
| **Can you pass (edge)** | oauth2-proxy `allowed_groups` | only `argocd-admins` / `argocd-developers` |
| **What you may do** | Argo CD RBAC | edge: `policy.default` for all; native: `g, <group>, <role>` per group |
| **Which IdP** | `provider` + `issuer` (edge) / `oidc.config` (native) | `keycloak-oidc` (swap for `entra-id`, `google`, …) |

The edge pattern's **isolation boundary is authentication at the edge**: the app
behind the proxy needs no OIDC code of its own, so one proxy protects many apps
uniformly. The native pattern trades that generality for **real per-user
identity + CLI SSO** inside Argo CD specifically.

---

## Local vs production

| | This training | Production |
| --- | --- | --- |
| Keycloak mode | `start-dev`, file DB, 1 Pod, HTTP | `start` (optimized), external Postgres, TLS, HA, Operator-managed |
| Issuer resolution | `/etc/hosts` + CoreDNS hosts entry | Keycloak behind Ingress/DNS at one hostname both sides resolve |
| Secrets | committed demo values | Vault / External Secrets, never in Git |
| Exposure | `kubectl port-forward` | Istio / Ingress + TLS; edge mode keeps `argocd-server` reachable *only* via the proxy |
| Realm source | JSON ConfigMap in Git | same JSON, managed by Operator/Terraform, federated with LDAP/AD |
| oauth2-proxy session | encrypted cookie | cookie or Redis-backed session store for HA |

Everything in the right-hand column is a **configuration / infrastructure**
change. The authentication *architectures* — proxy at the edge, and Argo CD's
native OIDC — are identical to production.

> 右列全是**配置 / 基础设施**层面的改动;两种认证**架构**(边缘代理 + Argo CD 原生
> OIDC)在本地和生产完全一致。
