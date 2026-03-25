# Data Flows

How telemetry moves through the Secure Observability Stack — from instrumented application to Grafana dashboard.

---

## Metrics flow

```
Application / Infrastructure
  │
  │  Exposes /metrics endpoint (Prometheus format)
  ▼
Grafana Agent (River config)
  │  prometheus.scrape — polls every 15s
  │  prometheus.remote_write
  ▼
Mimir Distributor (port 9009, /api/v1/push)
  │  Validates, de-duplicates, enforces limits
  │  Replicates to N ingesters (replication_factor)
  ▼
Mimir Ingesters (in-memory, WAL)
  │  Flushes blocks every 2h
  ▼
S3 (blocks storage, KMS encrypted)
  │
  │  On query:
  ▼
Mimir Store Gateway (serves S3 blocks)
  │
Mimir Query Frontend → Querier
  │  PromQL evaluation
  ▼
Grafana (datasource: Mimir)
  │  Dashboard panel renders result
  ▼
User browser
```

**Latency:** Metrics are available in Grafana within ~30s of emission (scrape interval + ingest time).

---

## Logs flow

```
Application (stdout/stderr in container)
  │
  │  Docker daemon buffers logs
  ▼
Grafana Agent (loki.source.docker)
  │  Reads via Docker API
  │  Applies label extraction (container name, service, level)
  │  Drops debug-level logs (configurable)
  │  loki.write
  ▼
Loki Distributor (port 3100, /loki/api/v1/push)
  │  Validates, enforces ingestion rate limits
  │  Routes to ingester
  ▼
Loki Ingesters (in-memory chunks, WAL)
  │  Flushes chunks every ~5min or on size threshold
  ▼
S3 (chunks + index, KMS encrypted)
  │
  │  On query:
  ▼
Loki Querier
  │  LogQL evaluation
  │  Fetches chunks from S3
  ▼
Grafana (datasource: Loki)
  │  Logs panel / Explore
  ▼
User browser
```

**Latency:** Log lines available in Grafana within ~15–30s of being written to stdout.

---

## Traces flow

```
Application (instrumented with OpenTelemetry SDK)
  │
  │  OTLP gRPC/HTTP export to Grafana Agent
  ▼
Grafana Agent (otelcol.receiver.otlp)
  │  otelcol.exporter.otlp → Tempo
  ▼
Tempo Distributor (port 4317 gRPC, 4318 HTTP)
  │  Validates, routes by trace ID
  ▼
Tempo Ingesters (in-memory, WAL)
  │  Flushes blocks every ~5min
  ▼
S3 (trace blocks, KMS encrypted)
  │
  │  Generates RED metrics from trace data:
  ▼
Tempo Metrics Generator
  │  prometheus.remote_write → Mimir
  │  (Rate, Error, Duration per service — no instrumentation needed)
  ▼
  │  On query:
Tempo Querier
  │  Fetches trace blocks from S3
  │  Returns full trace with spans
  ▼
Grafana (datasource: Tempo)
  │  Trace viewer / Service graph
  ▼
User browser
```

**Latency:** Traces available in ~30–60s. Service graph metrics (from Metrics Generator) available within ~1min.

---

## Cross-signal correlation

The key value of the LGTM stack is jumping between signals in Grafana Explore:

**Metric spike → Logs:**
- Alert fires on high HTTP 5xx rate (Mimir metric)
- Click metric → "View logs" → Grafana runs equivalent Loki query for the same time window
- Correlation: `{service="api"} |= "error"` filtered to the spike window

**Log error → Trace:**
- Loki log line contains `traceID=abc123`
- Grafana's derived field regex extracts the traceID
- Click → opens Tempo trace view for that specific request
- See exactly which service/span failed and why

**Trace → Metrics:**
- Tempo trace shows a slow span in the `database` service
- Click → opens Mimir query for `database` service metrics in the same time window
- Confirm: connection pool exhaustion correlates with the trace latency

This correlation is configured in `grafana/provisioning/datasources/datasources.yml` via `tracesToLogsV2`, `tracesToMetrics`, and `derivedFields`.

---

## Audit log flow (security)

```
Grafana (login, permission changes, API key creation)
  │  GF_LOG_FILTERS captures audit events
  │  Written to container stdout
  ▼
Grafana Agent (loki.source.docker)
  │  Label: {app="grafana", type="audit"}
  ▼
Loki
  │
  ▼
Grafana "Security Audit Log" dashboard
  │  Query: {app="grafana"} |= "audit"
  ▼
Compliance evidence (SOC2 CC6.1, CC7.2)
```

```
AWS API calls (all services)
  │
  ▼
CloudTrail
  │  Encrypted with KMS CMK
  │  Object Lock (WORM) — immutable
  ▼
S3 (cloudtrail bucket)
  │  90-day query window via Athena (optional)
  ▼
Compliance evidence (SOC2 CC8.1)
```
