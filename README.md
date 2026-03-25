# Secure Observability Stack

> **Production-ready LGTM stack with enterprise security controls — deployed on AWS via Terraform.**

A reference implementation bridging two disciplines that are rarely designed together: **full-stack observability** (Grafana, Loki, Mimir, Tempo) and **enterprise security governance** (SOC2-aligned controls, least-privilege IAM, encryption at rest/in transit, audit logging).

Built for platform engineering teams operating in regulated environments — financial services, healthcare, public sector — where observability infrastructure itself must meet the same compliance bar as the systems it monitors.

---

## Why this exists

Most observability deployments treat security as a bolt-on. This stack inverts that: security controls are the foundation, and the observability tooling is deployed on top. The result is a stack that your security team approves *and* your engineering team actually uses.

```
┌─────────────────────────────────────────────────────┐
│                   Grafana (TLS, SSO, RBAC)          │
├──────────────┬──────────────┬────────────────────────┤
│  Mimir       │    Loki      │       Tempo            │
│  (Metrics)   │   (Logs)     │      (Traces)          │
├──────────────┴──────────────┴────────────────────────┤
│           Grafana Agent (OpenTelemetry)              │
├─────────────────────────────────────────────────────┤
│     AWS: VPC · ECS · KMS · IAM · S3 · CloudTrail   │
└─────────────────────────────────────────────────────┘
```

---

## Features

### Observability
- **Grafana** — unified dashboards, alerting, and on-call routing
- **Mimir** — horizontally scalable, multi-tenant Prometheus-compatible metrics
- **Loki** — log aggregation with label-based indexing (S3 backend)
- **Tempo** — distributed tracing with OpenTelemetry ingest
- **Grafana Agent** — unified telemetry collector (metrics + logs + traces)
- **Alertmanager** — alert routing with PagerDuty and Slack integrations

### Security controls
- **Encryption at rest** — KMS-managed keys for S3 (Loki/Mimir/Tempo storage)
- **Encryption in transit** — TLS termination at ALB, internal mTLS via service mesh
- **Least-privilege IAM** — per-service task roles, no wildcard policies
- **Network isolation** — private subnets, no public IP assignment on data plane
- **SSO integration** — Grafana configured for SAML/OIDC (Okta/Azure AD examples)
- **RBAC** — Grafana Organisations and Teams mapped to AD groups
- **Audit logging** — CloudTrail + Grafana audit log forwarded to Loki
- **Secret management** — AWS Secrets Manager, no secrets in environment variables
- **SOC2 alignment** — control mapping documented in `/docs/security/`

### Infrastructure
- **Terraform** — full IaC, remote state in S3 with DynamoDB locking
- **ECS Fargate** — serverless containers, no EC2 instance management
- **Multi-environment** — dev/prod parity with environment-specific tfvars
- **Docker Compose** — local development stack, mirrors production config

---

## Quick start

### Prerequisites

| Tool | Version |
|------|---------|
| Terraform | >= 1.5 |
| AWS CLI | >= 2.0 |
| Docker + Compose | >= 24.0 |
| `jq` | any |

### Local development (Docker Compose)

```bash
git clone https://github.com/YOUR_USERNAME/secure-observability-stack
cd secure-observability-stack

# Start the full local stack
docker compose -f docker/docker-compose.yml up -d

# Verify all services are healthy
./scripts/healthcheck.sh

# Open Grafana (admin / changeme_local)
open http://localhost:3000
```

### AWS deployment

```bash
# 1. Bootstrap remote state
cd terraform/environments/dev
terraform init
terraform apply -target=module.state_backend

# 2. Configure your tfvars
cp terraform.tfvars.example terraform.tfvars
# Edit: domain, SSO settings, alert destinations

# 3. Deploy
terraform plan
terraform apply

# 4. Retrieve Grafana URL and initial credentials
./scripts/get-outputs.sh dev
```

---

## Repository structure

```
secure-observability-stack/
│
├── terraform/
│   ├── modules/
│   │   ├── networking/        # VPC, subnets, security groups, ALB
│   │   ├── ecs/               # ECS cluster, task definitions, services
│   │   ├── iam/               # Task roles, instance profiles, policies
│   │   └── monitoring/        # CloudWatch, CloudTrail, alerting
│   └── environments/
│       ├── dev/               # Dev tfvars, backend config
│       └── prod/              # Prod tfvars, tighter controls
│
├── docker/
│   └── docker-compose.yml     # Full local stack
│
├── grafana/
│   ├── dashboards/            # Dashboard JSON (infrastructure, security, SLOs)
│   └── provisioning/          # Datasource and dashboard provisioning configs
│
├── prometheus/
│   └── prometheus.yml         # Scrape configs, recording rules
│
├── loki/
│   └── loki-config.yml        # Storage, retention, limits config
│
├── tempo/
│   └── tempo-config.yml       # Trace ingestion, S3 backend
│
├── alertmanager/
│   └── alertmanager.yml       # Routing, PagerDuty, Slack receivers
│
├── scripts/
│   ├── healthcheck.sh         # Verify all services responding
│   ├── get-outputs.sh         # Retrieve Terraform outputs
│   ├── rotate-secrets.sh      # Rotate Grafana API keys via Secrets Manager
│   └── backup-dashboards.sh   # Export dashboard JSON to git
│
└── docs/
    ├── architecture/
    │   ├── overview.md        # Architecture decisions and rationale
    │   └── data-flows.md      # How telemetry moves through the stack
    ├── runbooks/
    │   ├── incident-response.md
    │   ├── scaling.md
    │   └── disaster-recovery.md
    └── security/
        ├── soc2-control-mapping.md
        ├── threat-model.md
        └── hardening-checklist.md
```

---

## Included dashboards

| Dashboard | Description |
|-----------|-------------|
| Infrastructure Overview | CPU, memory, network across ECS services |
| Security Audit Log | Grafana login events, permission changes, API key usage |
| SLO Tracker | Error budget burn rate, availability by service |
| Loki Log Volume | Ingestion rate, retention burn, label cardinality |
| AWS Cost Correlation | CloudWatch billing metrics overlaid with load |
| Kubernetes Cluster | Node health, pod churn, resource saturation (optional) |

---

## Security architecture decisions

See [`docs/security/threat-model.md`](docs/security/threat-model.md) for the full threat model.

Key decisions:

1. **Loki/Mimir/Tempo storage on S3** with KMS encryption and bucket policies blocking public access and cross-account access by default.

2. **No long-lived credentials** — ECS task roles assume permissions at runtime via IMDS. AWS Secrets Manager handles Grafana's database password and SMTP credentials.

3. **Grafana runs as non-root** (UID 472) in a read-only container filesystem. The ECS task definition enforces this.

4. **Alert routing uses separate credentials per destination** — PagerDuty and Slack tokens are stored as separate Secrets Manager entries, not a shared config blob.

5. **Audit logs are immutable** — CloudTrail logs land in a dedicated S3 bucket with Object Lock (WORM) enabled. Grafana audit logs forward to Loki with a separate retention policy.

---

## SOC2 control mapping (excerpt)

| SOC2 Control | Implementation |
|-------------|----------------|
| CC6.1 — Logical access | Grafana SSO + RBAC, no shared credentials |
| CC6.3 — Access removal | SSO group membership controls Grafana access automatically |
| CC7.2 — System monitoring | CloudTrail + Grafana audit log → Loki |
| CC8.1 — Change management | All infra changes via Terraform, PR-reviewed |
| A1.2 — Availability monitoring | SLO dashboards, alerting, runbooks |

Full mapping in [`docs/security/soc2-control-mapping.md`](docs/security/soc2-control-mapping.md).

---

## Contributing

Pull requests welcome. Please read [`CONTRIBUTING.md`](CONTRIBUTING.md) first.

Areas where contributions are especially useful:
- Additional cloud providers (Azure, GCP Terraform modules)
- Helm chart version of the stack
- Additional dashboard JSON
- Hardening guides for specific compliance frameworks (HIPAA, PCI-DSS)

---

## Licence

MIT — use freely, attribution appreciated.

---

*Built by [Roger Robertson](https://linkedin.com/in/robertsonroger) — Senior Solutions Architect with experience deploying secure cloud infrastructure in regulated enterprise environments.*
