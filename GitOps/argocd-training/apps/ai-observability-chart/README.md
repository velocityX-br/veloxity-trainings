# ai-observability chart

Self-contained observability stack for AI agent workloads:

```
                       OTLP (grpc :4317 / http :4318)
  your app  ─────────────────────────────────────────────►  otel-collector
                                                                  │
                              traces: otlp/jaeger :4317           │  metrics: otlphttp
                                    ▼                            ▼
                                 jaeger                      prometheus
                            (all-in-one,                 (OTLP receiver +
                             memory storage,              scrape of collector
                             UI :16686)                    self-metrics :8888)
```

## Origin

This chart is a **1:1 Helm migration** of the manifests that used to run in the
`observability` namespace of the `kind-gardener-ai-mcp` cluster (applied by
hand with `kubectl apply` from the agent-chat project). Resource names, ports,
resource requests/limits and the collector pipeline are kept identical so the
migration can be diffed against the old cluster. Deliberate changes:

* `otel-loadgen` (a demo trace generator) was **not** migrated.
* Prometheus now scrapes the collector's *real* self-metrics port `:8888`; the
  old config pointed at `:8889`, which nothing ever listened on.
* Jaeger uses in-memory span storage (as before) — traces are lost on pod
  restart. Set `SPAN_STORAGE_TYPE=badger` + a PVC if you need durability.

## How it deploys (GitOps)

The chart is discovered by the `tenant-apps` ApplicationSet
(see [`../../appsets/apps.yaml`](../../appsets/apps.yaml)):

* `envs/dev.json` declares `{ app: ai-observability, stage: dev }`.
* The ApplicationSet fans it out to every cluster labelled
  `training=true, stage-dev=true` — locally that is the in-cluster destination
  of the `kind-gitops-training` cluster.
* The generated Argo CD Application `ai-observability-dev-in-cluster` installs
  this chart with `values-dev.yaml` into namespace `dev-ai-observability`.

Adding another stage = add `envs/<stage>.json` + `values-<stage>.yaml`. Nothing
in Argo CD needs to be touched — that is the point of the data-driven appset.

## Prerequisites

The lab network cannot reach docker.io, so images default to the SAP-internal
mirror. That mirror allows **anonymous pulls** (verified), so no pull secret is
needed — `imagePullSecrets: []` is the default.

> A stale secret is worse than none: if pods fail with
> `failed to fetch oauth token: ... 401`, the attached credentials have
> expired. Either refresh them or drop them (anonymous will work again).

If your artifactory instance enforces authentication, create a secret in the
target namespace and reference it via `imagePullSecrets`:

```bash
kubectl -n dev-ai-observability create secret docker-registry int-repo-cred \
  --docker-server=dockerio.int.repositories.cloud.sap \
  --docker-username=<user> --docker-password=<token>
```

On an open network, switch `*.image.repository` to `docker.io/...`
(collector: `ghcr.io/open-telemetry/opentelemetry-collector-releases/otelcol-contrib`).

## Using it from your laptop (port-forwards)

```bash
kubectl --context kind-gitops-training -n dev-ai-observability port-forward svc/otel-collector 4318:4318 &
kubectl --context kind-gitops-training -n dev-ai-observability port-forward svc/jaeger 16686:16686 &
```

Point your workload at the collector and link traces to the UI:

```bash
export OTEL_TRACES_EXPORTER=otlp
export OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf
export OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318
export OTEL_UI_BASE_URL=http://127.0.0.1:16686     # agent-chat turns this into trace links
```

### End-to-end smoke test

```python
from ai_observability import configure          # agent-chat's observability pkg
from opentelemetry import trace

configure("smoke-service")
with trace.get_tracer(__name__).start_as_current_span("smoke") as span:
    print(f"http://127.0.0.1:16686/trace/{span.get_span_context().trace_id:032x}")
trace.get_tracer_provider().force_flush()
```

The printed URL must open in Jaeger. Verify the collector accepted and exported
the span: `kubectl -n dev-ai-observability logs deploy/otel-collector`.

## Values

| Key | Default | Purpose |
| --- | --- | --- |
| `stage` | `base` | Stage label stamped on every resource |
| `imagePullSecrets` | `[]` | Pull secrets; the SAP mirror allows anonymous pulls — only needed if your artifactory enforces auth |
| `jaeger.image` | all-in-one `1.60.0` | Jaeger image |
| `jaeger.env.SPAN_STORAGE_TYPE` | `memory` | Span storage backend |
| `jaeger.service.ports.ui` | `16686` | Jaeger UI port |
| `otelCollector.image` | collector-contrib `0.117.0` | Collector image |
| `otelCollector.config.jaegerEndpoint` | `jaeger:4317` | Where traces are forwarded |
| `otelCollector.config.collectorName` | `ai-observability` | `collector.name` resource attribute |
| `otelCollector.config.debugVerbosity` | `detailed` | Debug exporter verbosity |
| `prometheus.enabled` | `true` | Deploy Prometheus (metrics pipeline target) |

Full defaults: [`values.yaml`](values.yaml).
