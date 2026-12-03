# oauth2-proxy Training — Edge Authentication for Argo CD with Keycloak

> 用 **oauth2-proxy + 自托管 Keycloak（OIDC）** 为 Argo CD 加上一层生产级的边缘认证。
> Put **production-grade edge authentication** in front of Argo CD using
> **oauth2-proxy** and a **self-hosted Keycloak** OIDC provider.

---

## 这是什么 / What this is

The `argocd-training/` module runs Argo CD in insecure mode with a local `admin`
account — fine for learning GitOps, but not how you expose a cluster control
plane in production. Its own config comments say the real cluster is *"fronted
by Istio + oauth2-proxy + Dex"*. **This module builds exactly that front door**,
in a laptop-sized but production-shaped way:

```
Browser ──▶ oauth2-proxy ──▶ (login) ──▶ Keycloak        ──▶ argocd-server
:4180        the auth edge              OIDC provider          Argo CD UI/API
```

- **oauth2-proxy** is a CNCF reverse proxy that solves authentication **once, at
  the edge**. Any unauthenticated request is bounced to the identity provider;
  only after a successful login is it proxied through to the app behind it. The
  same proxy can protect *any* app (Argo CD today, Grafana/Prometheus tomorrow)
  without those apps implementing OIDC themselves.
- **Keycloak** is the identity provider. It is a genuine, enterprise-grade,
  open-source OIDC server — the same thing many companies run in production —
  yet it is **free and fully self-hostable in the kind cluster**, needs **no
  external SaaS account**, and works **offline**. That is why it was chosen over
  Google/GitHub/Auth0: it is the closest "production-like + free" option.

> `argocd-training/` 用本地 `admin` + insecure 模式运行 Argo CD，适合学 GitOps，
> 但不是生产暴露控制面的方式——它自己的注释就写着生产环境是 *"Istio + oauth2-proxy
> + Dex"*。本模块就把这道"前门"真正搭起来：oauth2-proxy 在边缘统一做认证，背后接
> 自托管的 Keycloak（真正的企业级开源 OIDC，免费、可离线、无需任何外部账号）。

---

## 组件与部署方式 / Components & how they're deployed

Everything is deployed **via GitOps** — Argo CD Applications that pull the
**upstream Helm charts** and layer **our values from this repo** (multi-source
Applications). Nothing is installed by hand except the one root app-of-apps.

| Component | Chart (upstream) | Our config in Git |
| --- | --- | --- |
| **Keycloak** | `codecentric/keycloakx` `7.4.0` (Keycloak 26.x, upstream image) | `apps/keycloak/values.yaml` + realm import `apps/keycloak/manifests/realm-configmap.yaml` |
| **oauth2-proxy** | `oauth2-proxy/oauth2-proxy` `10.7.4` (app v7.15.x) | `apps/oauth2-proxy/values.yaml` + demo secret `apps/oauth2-proxy/manifests/secret.yaml` |
| **CoreDNS rewrite** | — (an idempotent `Sync`-hook Job) | `apps/coredns/coredns-rewrite.yaml` |
| **Argo CD native-OIDC config** | folded into the base `argo/argo-cd` chart values | base `argocd-training/cluster-config/argocd-values.yaml` (`configs.cm` / `configs.rbac` / `configs.secret`) |

> 所有组件都用**官方 Helm chart** 以 **GitOps** 方式部署：Argo CD Application 拉取
> 上游 chart，并叠加本仓库里的 values（multi-source Application）。只有一个 root
> app 需要手动 apply。Argo CD 自己的原生 OIDC 配置不是一个独立的 chart —— 它是
> base Argo CD release 的 values 的一部分（声明式，开机自愈），而不是对
> `argocd-cm` 打补丁。

### Identity as code（身份即代码）

The whole Keycloak realm — a confidential client for oauth2-proxy, a `groups`
claim mapper, two groups, and two demo users — is **imported declaratively** on
startup from `apps/keycloak/manifests/realm-configmap.yaml`. No clicking in the
admin console. In production this same realm is managed by the Keycloak Operator
or Terraform and federates with corporate LDAP/AD; the *shape* is identical.

| User | Password | Keycloak group |
| --- | --- | --- |
| `alice` | `password` | `argocd-admins` |
| `bob` | `password` | `argocd-developers` |

> 整个 Keycloak realm（client、groups、users、`groups` claim mapper）都通过启动时
> 的 realm import **声明式导入**，无需在控制台点点点。生产里同样的 realm 由
> Keycloak Operator / Terraform 管理并对接企业 LDAP/AD，**结构完全一致**。

---

## 🟢 开箱即用（本地 kind 集群）/ Works out of the box on a local kind cluster

This module is designed to come up **fully functional on a laptop kind cluster
with no external accounts, no SaaS, and no internet-only dependencies** — power
the machine on, run one command, and the whole auth stack reconciles itself.
Here is *why* it "just works":

1. **One command, everything else is GitOps.** The only manual step is applying
   the root app-of-apps (`./scripts/install.sh`). From there Argo CD pulls the
   upstream charts and this repo's values and brings up Keycloak, oauth2-proxy
   and the CoreDNS rewrite on its own. `syncPolicy.automated` + `selfHeal` means
   it **re-reconciles after every reboot** — no re-install, no `helm install`.

2. **Self-hosted identity — no external IdP.** Keycloak runs *inside* the
   cluster as the OIDC provider, so there is **no Google/GitHub/Auth0 account,
   no API key, and no outbound login dependency**. It even works **offline**.

3. **Identity is seeded automatically.** The realm, the `argocd` client, the
   `groups` mapper, and the demo users (`alice`, `bob`) are **imported on
   startup** from a ConfigMap — so the very first login already works, with no
   console clicking.

4. **The issuer hostname resolves on both sides, out of the box.** The one hard
   part of local OIDC — making the token `issuer` resolvable from *both* the
   browser and in-cluster Pods — is solved declaratively: a single
   `/etc/hosts` line for the browser, and an Argo CD-managed **CoreDNS rewrite**
   (`keycloak.training.local` → the Keycloak Service) for in-cluster clients.
   The rewrite is reapplied automatically by an idempotent Argo CD `Sync`-hook
   Job, so it survives CoreDNS restarts and machine reboots.

5. **No Ingress / LoadBalancer / TLS to set up.** Access is via plain
   `kubectl port-forward` (`./scripts/port-forward.sh`). Nothing depends on a
   cloud load balancer, a cert-manager issuer, or a public DNS name.

6. **Pinned chart versions + committed demo secrets = reproducible.** Every
   chart version is pinned (`keycloakx 7.4.0`, `oauth2-proxy 10.7.4`) and every
   secret is a committed throwaway demo value, so a fresh clone brings up the
   *exact same* working stack every time.

> 本模块按"**笔记本上的 kind 集群即可开箱即用**"设计：无需任何外部账号 / SaaS / 仅
> 在线依赖。开机后跑一条命令，整套认证栈自动对账拉起。原因：① 只有一条手动命令
> （apply root app），其余全走 GitOps 且自愈、重启自恢复；② 身份提供方 Keycloak
> 自托管在集群内，**无需 Google/GitHub/Auth0**，可离线；③ realm / client / 用户在
> 启动时自动导入，首次登录即可用；④ issuer 主机名两边都能解析（浏览器一行
> `/etc/hosts` + Argo CD 托管的 CoreDNS rewrite，幂等 Job 重启自愈）；⑤ 全程用
> `port-forward`，不依赖 Ingress / LB / TLS；⑥ chart 版本全部钉死、demo secret 已
> 提交，**可重复**——clone 下来每次都是同一套能跑的栈。

### Fresh-machine checklist（全新机器上从零到登录）

```text
power on ─▶ kind cluster + Argo CD come back (base module)
         ─▶ Argo CD auto-syncs: keycloak, oauth2-proxy, coredns-rewrite
         ─▶ realm + users imported, CoreDNS rewrite reapplied by the hook Job
         ─▶ ./scripts/port-forward.sh   (opens :8081 and :8180)
         ─▶ open http://localhost:8081  ▶  "LOG IN VIA KEYCLOAK"  ▶  alice / bob
```

Only two things are **ever** done by hand, and both are one-liners you run once:
`sudo` the `/etc/hosts` entry, and `./scripts/port-forward.sh` to expose the
ports to your browser. Everything else is reconciled by Argo CD.

---

## 快速开始 / Quick start

**Prerequisite:** the `argocd-training/` module is already installed (it provides
the kind cluster + Argo CD this module reuses).

This module supports **two login patterns**. **Native OIDC is the default** — just
run `./scripts/install.sh`. Edge auth is an optional imperative override
(`--edge`) for comparison; re-run `./scripts/install.sh` to return to native.

```bash
# 0) if you haven't yet, install the base module (kind cluster + Argo CD):
cd ../argocd-training && ./scripts/install.sh && cd -

# 0b) ONE-TIME: let your browser resolve the Keycloak issuer hostname
echo '127.0.0.1 keycloak.training.local' | sudo tee -a /etc/hosts

# ============ DEFAULT — NATIVE OIDC ("LOG IN VIA KEYCLOAK") ============
./scripts/install.sh                 # GitOps bootstrap (app-of-apps)
./scripts/port-forward.sh            # argocd-server :8081, Keycloak :8180
open http://localhost:8081           # Argo CD's own login page
#    click "LOG IN VIA KEYCLOAK" -> Keycloak
#    alice -> role:admin   |   bob -> role:readonly

# ============ OPTIONAL — EDGE AUTH (oauth2-proxy in front) ============
./scripts/install.sh --edge          # imperative, NON-persisted flip to edge
./scripts/port-forward.sh --edge     # oauth2-proxy :4180, Keycloak :8180
open http://localhost:4180           # -> redirected to Keycloak login
#    log in as  alice / password  (admins)  or  bob / password  (developers)
#    (run ./scripts/install.sh again to return to native OIDC)

# verify end to end (defaults to native; use --edge for the edge pattern)
./scripts/verify.sh
```

> ⚠️ Open Argo CD at **`http://localhost:8081`** — use `localhost`, **not**
> `127.0.0.1`. Argo CD treats them as different origins and rejects the login
> with *"Invalid redirect URL"* if the origin doesn't match its configured
> `url`.

Remove just this layer (keeps the base cluster): `./scripts/teardown.sh`.

---

## 它如何工作 / How it works

### Pattern A — edge auth (oauth2-proxy)

1. You browse to **`http://localhost:4180`** (oauth2-proxy). You have no session,
   so the proxy starts the OIDC flow and redirects your browser to **Keycloak**.
2. Keycloak authenticates you and (because the realm ships a `groups` mapper)
   issues a token containing your group membership.
3. oauth2-proxy validates the token, checks you are in an **allowed group**
   (`argocd-admins` / `argocd-developers`), sets an encrypted session cookie, and
   **proxies you through to `argocd-server`**.
4. Argo CD is configured with `users.anonymous.enabled=true`: it trusts that
   anything reaching it already passed the proxy, so you land in the UI without a
   second login. What you can *do* there is governed by Argo CD RBAC
   (`policy.default: role:readonly` by default).

> 边缘模式：浏览器访问 `:4180` → 无会话 → 跳转 Keycloak 登录 → Keycloak 签发含
> `groups` 的 token → oauth2-proxy 校验并检查用户是否在允许的组里 → 放行并反向代理
> 到 `argocd-server`。Argo CD 开启匿名访问（信任"已过代理"），能做什么由 RBAC 决定。

### Pattern B — native OIDC (Argo CD logs you in itself)

1. You browse to Argo CD's **own** UI at **`http://localhost:8081`** and click
   **"LOG IN VIA KEYCLOAK"**. Argo CD (its own OIDC client `argocd`) redirects
   your browser to **Keycloak**.
2. After login, Keycloak redirects back to `http://localhost:8081/auth/callback`;
   Argo CD redeems the code **server-side** and mints its own session token that
   carries your **real identity** (`sub`, `email`) and `groups`.
3. Argo CD RBAC maps the group to a role: `g, argocd-admins, role:admin` and
   `g, argocd-developers, role:readonly`. There is **no anonymous access** — you
   are a specific, named user, and `argocd login --sso` works from the CLI too.

> 原生模式：浏览器打开 Argo CD 自己的登录页 `:8081`，点 "LOG IN VIA KEYCLOAK" →
> 跳转 Keycloak → 登录后回调，Argo CD 服务端换取 token 并签发含**真实用户身份**与
> `groups` 的会话。RBAC 按组映射角色（admins=admin，developers=readonly），无匿名
> 访问，CLI 也能 `argocd login --sso`。

### 一个关键细节：issuer 必须两边可达 / The issuer must resolve on both sides

OIDC requires the token's `issuer` to be **one URL that resolves identically**
from the browser (which logs in) and from in-cluster clients (oauth2-proxy or
argocd-server, which fetch discovery/JWKS and verify the `issuer` claim).

`localhost` can't do this — inside a Pod `localhost` is the Pod itself, and the
port-forward port means nothing in-cluster. So the issuer is a real hostname,
**`http://keycloak.training.local:8180`**, made resolvable on both sides:

- **Browser:** one line in `/etc/hosts` → `127.0.0.1 keycloak.training.local`
  (the port-forward binds `:8180` to Keycloak).
- **In-cluster:** `install.sh` adds a **CoreDNS `hosts` entry** mapping
  `keycloak.training.local` → the Keycloak Service ClusterIP, and the Service
  listens on `:8180`, so the *same* `host:port` works from any Pod.

This is the laptop equivalent of production's "Keycloak behind an Ingress at one
hostname that both users and in-cluster services resolve". It is the single most
common cause of *"OIDC works in the browser but the server gets `issuer did not
match`"* — solved here once, for both patterns.

> issuer 必须是**一个两边都能解析的 URL**。`localhost` 做不到（pod 里的 localhost
> 是自己）。所以用真实主机名 `keycloak.training.local:8180`：浏览器靠 `/etc/hosts`
> 一行解析，集群内靠 `install.sh` 写入的 CoreDNS hosts 条目解析，且 Service 直接
> 监听 `:8180`。这等价于生产里 Keycloak 挂在 Ingress 同一域名下。

---

## 练习 / Exercises

1. **Compare the two patterns.** Run `./scripts/install.sh` (edge auth), log in,
   then `./scripts/install.sh --native` (native OIDC) and log in again. Notice
   the difference: edge auth sees everyone as *anonymous* (one default role);
   native OIDC gives Argo CD your **real identity + `groups`**, maps groups to
   roles (`g, argocd-admins, role:admin`), and enables CLI SSO
   (`argocd login localhost:8081 --sso`). Both reuse the same Keycloak realm.
2. **Lock it down to admins only.** In `apps/oauth2-proxy/values.yaml` change
   `allowed_groups` to just `["argocd-admins"]`, commit, let Argo CD sync, and
   confirm `bob` is now rejected while `alice` still gets in. (For native mode,
   the equivalent is dropping the `argocd-developers` line from `policy.csv` in
   the base `argocd-training/cluster-config/argocd-values.yaml` under
   `configs.rbac`, then re-syncing the base Argo CD release.)
3. **Protect a second app.** Add `podinfo` as another `upstreams` entry (with
   path routing) and watch the same proxy gate both apps.

> 练习：①依次跑 `install.sh`（边缘）和 `install.sh --native`（原生 OIDC），对比两种
> 模式——边缘把所有人当匿名，原生给 Argo CD 真实身份 + `groups` 并做 group→role 映射、
> 支持 CLI SSO；②把访问收紧到只剩 admins（边缘改 `allowed_groups`，原生删 `policy.csv`
> 里的 developers 行）；③让同一个代理再保护一个应用。

---

## ⚠️ 安全提示 / Security notes

- Every secret here (client secret, cookie secret, user passwords, Keycloak
  bootstrap admin) is a **throwaway demo value committed for reproducibility**.
  Never reuse them. In production these come from Vault / External Secrets and
  are never in Git.
- Keycloak runs `start-dev` with an ephemeral file DB — the **only**
  non-production shortcut, taken to keep it to a single Pod on a laptop.
- Anonymous Argo CD access is safe **only** because `argocd-server` is reached
  *exclusively* through the proxy. This module enforces that by never
  port-forwarding `argocd-server` directly; in production the same guarantee
  comes from Istio / NetworkPolicy.
