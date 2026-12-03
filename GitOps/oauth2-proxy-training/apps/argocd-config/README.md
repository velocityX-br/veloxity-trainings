# `apps/argocd-config/` — reference only (NOT synced by Argo CD)

These files document how Argo CD is configured for each auth pattern. **None of
them is a child of an Argo CD Application** — they are not Git-synced. They
exist as a readable, single-file reference for what the live config looks like.

Where the config actually comes from now:

| Config | Pattern | Source of truth (declarative?) |
| --- | --- | --- |
| `native-oidc/argocd-cm-patch.yaml` | native OIDC | **declarative** — folded into the base `argocd-training` Helm values (`cluster-config/argocd-values.yaml`, `configs.cm`). Restored on boot by the Argo CD release. |
| `native-oidc/argocd-rbac-cm-patch.yaml` | native OIDC | **declarative** — base Helm values `configs.rbac`. |
| `native-oidc/argocd-secret-patch.yaml` | native OIDC | **declarative** — base Helm values `configs.secret.extra`. |
| `argocd-cm-patch.yaml` | edge auth | imperative — applied by `scripts/install.sh --edge` (a non-persisted demo override). |
| `argocd-rbac-cm-patch.yaml` | edge auth | imperative — same as above. |

Native OIDC is the default and is fully declarative: after a machine restart,
Argo CD comes back with "LOG IN VIA KEYCLOAK" already configured, with no script
run. Edge auth is an optional imperative override for comparison
(`./install.sh --edge`); re-run `./install.sh` to return to native OIDC.
