# Architecture Overview

## Design philosophy

This stack is built on a single principle: **observability infrastructure must meet the same security bar as the systems it monitors.**

In regulated environments, the monitoring stack often becomes a high-value target precisely because it has broad read access across production systems. A compromised Grafana instance with poorly-scoped datasource credentials is a significant blast radius. This architecture treats that threat model seriously.

---

## Key decisions

### 1. LGTM over all-in-one SaaS

Grafana's composable stack (Loki + Mimir + Tempo + Grafana) was chosen over alternatives like Datadog or Splunk for four reasons:

- **Data residency** — all telemetry stays within the customer's AWS account and region. No data leaves to a third-party vendor. This matters for GDPR, financial services regulations, and customers with data sovereignty requirements.
- **No vendor lock-in** — Loki, Mimir, and Tempo use open standards (Prometheus, OpenTelemetry). Switching backends does not require re-instrumenting applications.
- **Cost predictability** — S3 storage costs are predictable and scale linearly. Per-host/per-seat SaaS pricing creates budget surprises as infrastructure grows.
- **Security control** — full control over access, encryption keys, and data retention. No dependency on a vendor's security posture for your telemetry data.

### 2. ECS Fargate over Kubernetes

The stack runs on ECS Fargate rather than EKS for the observability layer itself, for one pragmatic reason: **we should not require customers to run Kubernetes in order to monitor Kubernetes.** ECS Fargate provides serverless container execution with lower operational overhead and no control plane to manage. An optional Helm chart for Kubernetes deployment is on the roadmap.

### 3. S3 as the storage backend

All three data backends (Mimir, Loki, Tempo) use S3 for long-term object storage. S3 was chosen over EBS/EFS for:

- **Durability** — S3's 11-nines durability exceeds what a self-managed disk setup can achieve
- **Cost** — S3 Standard-IA is significantly cheaper than EBS for write-once, read-rarely telemetry data
- **Security controls** — bucket policies, KMS CMK encryption, Object Lock (WORM), and versioning are mature AWS-native capabilities

### 4. Per-service IAM task roles

Each ECS service (Grafana, Mimir, Loki, Tempo) has its own IAM task role with only the permissions it needs. This is a deliberate departure from the common pattern of a shared ECS execution role.

The risk of a shared role: if any one service is compromised, the attacker has S3 read/write access to all telemetry data. With per-service roles, a compromised Grafana container cannot read S3 at all — only Mimir, Loki, and Tempo have storage permissions, scoped to their own buckets.

### 5. Secrets Manager over environment variables

Secrets (Grafana DB password, SMTP credentials, Alertmanager webhook URLs) are stored in AWS Secrets Manager and injected at container startup via the ECS secrets mechanism. They are never written to task definition environment variables, which are visible in the ECS console and CloudTrail.

---

## Data flow (AWS deployment)

```
 Applications and infrastructure in the VPC
   │  collectors (Grafana Alloy or Prometheus) run next to the workloads
   │
   ├── metrics: Prometheus remote-write ──► Mimir  ─┐
   ├── logs:    Loki push API ────────────► Loki   ─┼─► S3 (one bucket each, KMS CMK,
   └── traces:  OTLP gRPC/HTTP ───────────► Tempo  ─┘        TLS-only bucket policies)
                                              │
                         Tempo metrics generator → Mimir (RED metrics, service graph)

 Mimir, Loki, Tempo: ECS Fargate, private subnets, found via Cloud Map DNS (<service>.<project>-<env>.internal)

 Users ──HTTPS──► ALB (TLS 1.2+, access logs) ──► Grafana (ECS Fargate, private subnets)
                                                    │  SSO through OpenID Connect (Okta, Entra ID)
                                                    │  state in RDS PostgreSQL (encrypted, private)
                                                    └► queries Mimir, Loki, Tempo

 Every AWS API call ──► CloudTrail ──► S3 audit bucket (Object Lock)
                                  └──► EventBridge security rules ──► SNS (KMS-encrypted)
```

See [`data-flows.md`](data-flows.md) for detailed per-request traces through the stack.

---

## Scaling considerations

| Component | Scaling approach |
|-----------|-----------------|
| Grafana | ECS service autoscaling on CPU (stateless; state in RDS PostgreSQL) |
| Mimir | Microservices mode: distributor, ingester, querier, compactor scale independently |
| Loki | Microservices mode mirrors Mimir pattern |
| Tempo | Distributor + ingester + querier scale independently |
| S3 | Managed — no action required |

This stack runs Mimir, Loki and Tempo in monolithic (single-binary) mode, one task each, which is simpler to operate for moderate volumes. See [`../runbooks/scaling.md`](../runbooks/scaling.md) for when and how to move to microservices mode.
