# Querying the training cluster with the ArgoCD MCP — 说明

## TL;DR

The [argoproj-labs **ArgoCD MCP server**](https://github.com/argoproj-labs/mcp-for-argocd)
lets an AI assistant query Argo CD over its REST API. This repo's training
cluster can serve as the MCP's backend so you can inspect Applications,
resource trees, and workload logs **read-only** from an assistant.

One command wires it up:

```bash
./scripts/setup-mcp.sh
```

> 这个 MCP 让 AI 助手通过 Argo CD 的 REST API 只读查询集群。运行
> `scripts/setup-mcp.sh` 即可把本地训练集群接上 MCP：自动开启 admin 的
> apiKey、起一个自愈的 port-forward、签发 token，并打印要粘到 OpenCode
> 配置里的那段环境变量。

---

## Why each piece is needed

| Requirement | Why | Where it lives |
|---|---|---|
| `admin` account with **apiKey** | The MCP authenticates with a bearer token, not SSO. The local `admin` must be allowed to mint one. | `cluster-config/argocd-values.yaml` → `configs.cm.accounts.admin: apiKey, login` (so a fresh `install.sh` already has it) |
| A reachable **HTTP endpoint** | The chart keeps `argocd-server` as a ClusterIP service. The MCP (a local process) needs `127.0.0.1:<port>`. | `scripts/setup-mcp.sh` starts a self-healing `kubectl port-forward` keeper at `~/.argocd-pf/keep-<port>.sh` |
| An **API token** | Passed to the MCP as `ARGOCD_API_TOKEN`. | Minted at runtime by `setup-mcp.sh` (never committed) |
| MCP **server entry** | Tells OpenCode how to launch and configure the MCP. | Your OpenCode config, **outside this repo** |

> `server.insecure: true` 已在 values 里（训练用明文 HTTP），所以 MCP 直接用
> `http://` 即可，无需处理 TLS。

---

## The MCP config block

`setup-mcp.sh` prints this with a freshly minted token. It goes into your
**personal** OpenCode config (e.g. `~/.config/opencode/opencode.json`), which is
outside this repository and is **never committed** — it holds secrets:

```json
"io.github.argoproj-labs/mcp-for-argocd": {
  "type": "local",
  "command": ["npx", "-y", "argocd-mcp", "stdio"],
  "enabled": true,
  "environment": {
    "ARGOCD_BASE_URL": "http://127.0.0.1:8090/",
    "ARGOCD_API_TOKEN": "<minted by setup-mcp.sh>",
    "MCP_READ_ONLY": "true"
  }
}
```

`MCP_READ_ONLY=true` blocks sync/delete/action calls — the assistant can only
read. Restart OpenCode (or reload MCP servers) after editing the config.

> Token 是机密，只放本地配置，不要提交。改完配置记得重启 OpenCode 让新环境生效。

---

## Tool parameter quirks

The MCP's argument names are not all obvious. Confirmed working against this
cluster:

| Tool | Key arguments |
|---|---|
| `get_appproject` | `projectName` (not `name`) |
| `get_resources` | `applicationName` **+** `applicationNamespace: "argocd"` |
| `get_application_workload_logs` | `applicationNamespace`, `container`, and `resourceRef` including **`uid`** |
| `get_resource_events` | flat fields: `resourceUID`, `resourceNamespace`, `resourceName` |
| `get_resource_actions` | `applicationNamespace` + `resourceRef.uid` |
| everything else | `applicationName` (+ optional `applicationNamespace`) |

---

## Lifecycle notes

- **Not reboot-safe.** The port-forward keeper is a background process, not a
  service. After a reboot (or after `teardown.sh`), rerun `./scripts/setup-mcp.sh`.
- **Rebuilds are fine.** Because the apiKey capability is in
  `argocd-values.yaml`, a fresh `./scripts/install.sh` already supports token
  minting — you only need `setup-mcp.sh` to (re)create the forward and token.
- **Pointing elsewhere.** To aim the MCP at a different Argo CD (e.g. a real
  landscape behind SSO), change `ARGOCD_BASE_URL`/`ARGOCD_API_TOKEN` in your
  config; this script and cluster are only about the local training instance.

> 重启电脑或执行 `teardown.sh` 后 port-forward 会断，重跑 `setup-mcp.sh` 即可；
> 由于 apiKey 已写进 values，重装集群后无需再手动开启。
