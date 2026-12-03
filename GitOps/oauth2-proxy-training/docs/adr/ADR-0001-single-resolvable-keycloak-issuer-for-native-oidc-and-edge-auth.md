# Architecture Decision Record

## ADR-0001: Single Resolvable Keycloak Issuer for Argo CD Native OIDC and oauth2-proxy Edge Auth

| .            | .                 |
|--------------|-------------------|
| Date         | 2026-12-03        |
| Version      | V1.0              |
| Status       | Accepted          |
| Acceptance   | Accepted          |
| Contributors | GitOps Training   |
| Reviewers    |                   |

__Version History__

| Version | Date       | Changes         |
|---------|------------|-----------------|
| 1.0     | 2026-12-03 | Initial version |

## Summary

The `oauth2-proxy-training` module supports two Keycloak-backed login patterns
for Argo CD — **edge auth** (oauth2-proxy in front of Argo CD) and **native
OIDC** (Argo CD's own `oidc.config`) — against one self-hosted Keycloak. Both
patterns use a single OIDC issuer, `http://keycloak.training.local:8180`, that
resolves identically from the browser and from in-cluster clients. The browser
resolves it via `/etc/hosts`; in-cluster Pods resolve it via a CoreDNS `hosts`
entry pointing at the Keycloak Service, which is exposed on `:8180`. The
`argocd` confidential client does not require PKCE.

## Context

The module demonstrates authentication for Argo CD on a local kind cluster
(`gitops-training`), deploying Keycloak (`codecentric/keycloakx` 7.4.0) and
oauth2-proxy (`oauth2-proxy/oauth2-proxy` 10.7.4) via official Helm charts and
GitOps. Argo CD (v3.6.3) is the base module reused by this layer.

OIDC requires the token's `issuer` to be a URL that both the **browser** (which
performs login) and **in-cluster clients** (oauth2-proxy for edge auth,
argocd-server for native OIDC) can reach and verify. The in-cluster client both
fetches discovery/JWKS and verifies that the token's `issuer` claim equals the
configured issuer.

The original edge-auth setup used `http://localhost:8180` as the issuer and
worked around the in-cluster unreachability of `localhost` by splitting
oauth2-proxy's URLs (browser-facing `login_url` on `localhost`, server-side
`redeem_url`/`oidc_jwks_url`/`profile_url` on the in-cluster Service DNS).
Adding native OIDC exposed the limits of that approach:

* Inside a Pod, `localhost` always resolves to the Pod itself (hardcoded
  `127.0.0.1 localhost` in `/etc/hosts`), and cannot be overridden by
  `hostAliases`.
* The port-forward port `:8180` is meaningful only on the laptop; the Keycloak
  Service listened on `:80`, not `:8180`.
* Argo CD's native `oidc.config` does not support a separate internal issuer
  alias (upstream issue open), so it cannot replicate oauth2-proxy's URL split
  and would fail with an `issuer did not match` error.

A second problem surfaced during validation: the `argocd` client had
`pkce.code.challenge.method: S256` set, which makes Keycloak **require** PKCE.
Argo CD's confidential `argocd` client does not send a `code_challenge`, so
login failed with `invalid_request: Missing parameter: code_challenge_method`.

## Decision Drivers

* The issuer must be one URL reachable and verifiable from both the browser and
  in-cluster Pods.
* Both patterns should share the same Keycloak realm, users, and groups.
* The native-OIDC login must complete end to end (redirect, code redemption,
  group→role RBAC).
* The setup should stay close to the production pattern (Keycloak behind an
  Ingress at one hostname both users and services resolve).
* Minimal changes to the already-validated edge-auth pattern.

## Considered Options

* Single resolvable hostname `keycloak.training.local:8180` (browser via
  `/etc/hosts`, in-cluster via CoreDNS `hosts` + Service on `:8180`).
* Keep `localhost:8180` as the issuer and make it resolvable in-cluster.
* Route Argo CD through its embedded Dex as an intermediary to bypass issuer
  verification.

## Decision Outcome

Chosen option: **single resolvable hostname `keycloak.training.local:8180`**.

* Keycloak `KC_HOSTNAME` is set to `http://keycloak.training.local:8180`, and the
  Keycloak Service is exposed on `:8180` (`service.httpPort: 8180`).
* The browser resolves the host through one `/etc/hosts` line
  (`127.0.0.1 keycloak.training.local`); the port-forward binds `:8180`.
* `install.sh` adds a CoreDNS `hosts` block mapping `keycloak.training.local` to
  the Keycloak Service ClusterIP, so the same `host:port` works from any Pod.
* Because the issuer is identical on both sides, oauth2-proxy drops its split
  `login_url`/`redeem_url`/`jwks_url` workaround and uses plain OIDC discovery.
* A confidential `argocd` client is added to the realm **without** a PKCE
  requirement, with redirect URIs under `http://localhost:8081`.
* Native-OIDC Argo CD config (`oidc.config` + group→role RBAC
  `g, argocd-admins, role:admin`, `g, argocd-developers, role:readonly` + the
  client secret) is **folded into the base Argo CD Helm values**
  (`argocd-training/cluster-config/argocd-values.yaml`: `configs.cm` /
  `configs.rbac` / `configs.secret`), so it is declarative and restored on boot
  by the Argo CD release itself. Native OIDC is the **default**; `install.sh
  --edge` is an imperative, non-persisted override that flips Argo CD to the
  oauth2-proxy edge pattern for comparison.

### Consequences

* Good, because one issuer is verified identically in the browser and in-cluster,
  eliminating the `issuer did not match` failure for both patterns.
* Good, because it is the laptop equivalent of production's single-hostname
  Ingress model, so the architecture transfers unchanged.
* Good, because oauth2-proxy's config simplifies to standard discovery.
* Good, because native OIDC yields real per-user identity, group→role RBAC, and
  CLI SSO (`argocd login --sso`).
* Bad, because the user must add one `/etc/hosts` line once per machine.
* Bad, because `install.sh` and `teardown.sh` must patch and later revert the
  shared CoreDNS ConfigMap, which is cluster-wide state outside the module.
* Neutral, because the Keycloak Service now listens on `:8180` instead of the
  chart default `:80`.

## Pros and Cons of the Options

### Decision Matrix

| Options / Decision Driver | `keycloak.training.local:8180` | Keep `localhost:8180` | Dex intermediary |
|---------------------------|--------------------------------|-----------------------|------------------|
| Issuer reachable both sides | 🟢 Yes | 🔴 No | 🟡 Partial |
| Works for native OIDC | 🟢 Yes | 🔴 No | 🟡 Indirect |
| Matches production model | 🟢 Yes | 🔴 No | 🔴 No |
| Zero host-file changes | 🔴 No | 🟢 Yes (but broken) | 🟢 Yes |
| Login via Keycloak directly | 🟢 Yes | 🟢 Yes | 🔴 No (via Dex) |

### Single resolvable hostname

* Good, because the issuer is genuinely the same URL for the browser and Pods.
* Good, because it removes the oauth2-proxy URL split and mirrors production.
* Bad, because it needs a one-time `/etc/hosts` edit and a CoreDNS patch.

### Keep `localhost:8180`

* Good, because it needs no host-file change.
* Bad, because `localhost` is unreachable in-cluster and the port does not match
  the Service — fundamentally impossible for the native-OIDC server side.

### Dex intermediary

* Good, because Dex supports internal issuer handling.
* Bad, because the login button becomes Dex rather than a direct Keycloak login,
  and it adds an extra component and indirection the training does not want.

## Additional Information

Validation performed end to end on the kind cluster:

* Helm renders for keycloakx and oauth2-proxy, and the realm JSON parse, all
  succeed; all scripts pass `bash -n`.
* argocd-server reports `sso: true` and creates the `argocd` client app with no
  issuer-mismatch error after the CoreDNS entry is added.
* `/auth/login` returns `303` to
  `http://keycloak.training.local:8180/realms/argocd/protocol/openid-connect/auth`
  with `client_id=argocd` and `redirect_uri=http://localhost:8081/auth/callback`.
* alice (`argocd-admins`) logs in, token carries `groups: ['argocd-admins']`,
  and can delete apps / create clusters (admin).
* bob (`argocd-developers`) logs in, token carries `groups: ['argocd-developers']`,
  can get apps but cannot delete (readonly).
* Issuer in all tokens is `http://keycloak.training.local:8180/realms/argocd`.

Note: a browser-level proxy plugin that rewrites requests to
`keycloak.training.local:8180` (scheme/host/port) causes a Keycloak
"Invalid redirect URL" error even though the backend is correct; the host must
be added to the proxy's bypass list, or a direct-connect browser (e.g. Safari
without the plugin) used.

All secrets in this module (client secrets, cookie secret, user passwords,
Keycloak bootstrap admin) are throwaway demo values committed for
reproducibility and must never be reused.

## Decision

Accepted on 2026-12-03. Keycloak issues tokens under
`http://keycloak.training.local:8180/realms/argocd`, resolvable from the browser
(`/etc/hosts`) and in-cluster (CoreDNS `hosts` + Service on `:8180`). Both the
edge-auth and native-OIDC patterns share this issuer; the `argocd` confidential
client does not require PKCE.
