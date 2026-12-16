# Secure Observability Stack

[![CI](https://github.com/rogerrobertson-ops/SecureObservabilityStack/actions/workflows/ci.yml/badge.svg)](https://github.com/rogerrobertson-ops/SecureObservabilityStack/actions/workflows/ci.yml)

> **The Grafana LGTM stack (Loki, Grafana, Tempo, Mimir) on AWS, with security controls built in from the start, deployed with Terraform.**

A reference implementation that brings together two things usually designed separately:
**full-stack observability** (metrics, logs and traces in Grafana) and **security governance**
(least-privilege IAM, encryption with a customer managed key, immutable audit logs, security event alerting).

It is aimed at platform teams in regulated sectors (financial services, healthcare, public sector),
where the monitoring platform has to meet the same bar as the systems it monitors. A Grafana that can
read every log in the company is a high-value target, and this design treats it as one.

---

## Architecture

```mermaid
flowchart LR
    subgraph VPC["VPC (private subnets unless noted)"]
        direction LR
        W["Workloads +<br/>Alloy / Prometheus"] -->|remote write| M[Mimir]
        W -->|push| L[Loki]
        W -->|OTLP| T[Tempo]
        T -->|span metrics| M
        G[Grafana] --> M & L & T
        G --> DB[(RDS PostgreSQL)]
        ALB["ALB · TLS 1.2+<br/>(public subnets)"] --> G
    end
    U((Users)) -->|HTTPS| ALB
    IdP[Okta / Entra ID] -. OIDC .- G
    M & L & T --> S3[("S3 · one bucket each<br/>KMS-encrypted")]
    CT[CloudTrail] --> AB[("Audit bucket<br/>Object Lock")]
    CT --> EB[EventBridge rules] --> SNS[SNS security alerts]
```

| Layer | What runs | Where |
|-------|-----------|-------|
| Entry | Application Load Balancer, TLS 1.2/1.3, HTTP→HTTPS redirect, access logs | Public subnets |
| Visualisation | Grafana, SSO through OpenID Connect, autoscaling | ECS Fargate, private subnets |
| Storage engines | Mimir (metrics), Loki (logs), Tempo (traces), monolithic mode, found via Cloud Map DNS | ECS Fargate, private subnets |
| State | S3 bucket per signal (KMS, versioned, TLS-only); RDS PostgreSQL for Grafana | Private |
| Audit | Multi-region CloudTrail → Object Lock bucket; EventBridge → SNS for security events | Account-wide |

More detail in [`docs/architecture/overview.md`](docs/architecture/overview.md) and
[`docs/architecture/data-flows.md`](docs/architecture/data-flows.md).

---

## Security controls

**Identity and access**
- Grafana single sign-on through OpenID Connect (Okta, Microsoft Entra ID); roles come from IdP groups and anyone without a mapped role is refused
- One IAM task role per service: Grafana's has no AWS permissions at all; Mimir, Loki and Tempo can each reach only their own bucket, and use the key only through S3
- No long-lived credentials: task roles for AWS, Secrets Manager for passwords (the RDS password is generated and rotated by RDS)

**Encryption**
- One customer managed KMS key, rotated yearly, for S3, RDS, Secrets Manager, CloudWatch Logs and SNS
- TLS enforced by every bucket policy; TLS required to the database; TLS 1.2+ at the ALB

**Network**
- Only the ALB is public. Every task and the database run in private subnets with no public IP
- Security groups allow only the flows the stack needs; the VPC's default security group allows nothing
- S3 gateway endpoint keeps storage traffic on the AWS network; VPC Flow Logs for all traffic

**Audit and detection**
- Multi-region CloudTrail with log file validation, stored with S3 Object Lock (WORM)
- EventBridge alerts on KMS key disable or deletion, CloudTrail tampering, bucket policy changes and AccessDenied errors
- Grafana's request log in Loki, with a "Grafana Access & Security" dashboard and alerts on login spikes and new accounts

**Containers**
- Non-root users and read-only root filesystems for every service; no ECS Exec; deployment circuit breakers with automatic rollback

The [threat model](docs/security/threat-model.md) walks through these with STRIDE, including what is
**not** covered. The [SOC 2 control mapping](docs/security/soc2-control-mapping.md) links each control to the code.

---

## Run it locally

Needs Docker with Compose v2.

```bash
git clone https://github.com/rogerrobertson-ops/SecureObservabilityStack.git
cd SecureObservabilityStack

docker compose -f docker/docker-compose.yml up -d
WAIT_SECONDS=120 ./scripts/healthcheck.sh
```

Open Grafana at <http://localhost:3000> (`admin` / `changeme_local`, or set `GRAFANA_ADMIN_PASSWORD`).
Two dashboards are provisioned: **Observability Stack Health** and **Grafana Access & Security**.

The local stack mirrors the AWS one with filesystem storage. Prometheus scrapes every component, evaluates
the alert rules and writes to Mimir. Alloy collects every container's logs into Loki and receives
OpenTelemetry traces on `localhost:4317` (gRPC) and `localhost:4318` (HTTP), so you can point an
instrumented app at it.

| Service | URL |
|---------|-----|
| Grafana | <http://localhost:3000> |
| Prometheus | <http://localhost:9090> |
| Alertmanager | <http://localhost:9093> |
| Alloy UI | <http://localhost:12345> |
| Mimir / Loki / Tempo APIs | `:9009` / `:3100` / `:3200` |

---

## Deploy to AWS

Needs Terraform ≥ 1.10, the AWS CLI, an ACM certificate for your Grafana host name, and two availability zones.

```bash
# 1. Once per account: the encrypted, versioned state bucket
cd terraform/bootstrap
terraform init && terraform apply

# 2. Configure an environment
cd ../environments/dev
cp backend.hcl.example backend.hcl            # set the bucket from step 1
cp terraform.tfvars.example terraform.tfvars  # domain, certificate, SSO, alert email
terraform init -backend-config=backend.hcl

# 3. Deploy
terraform plan -out=tfplan
terraform apply tfplan

# 4. DNS target and admin login
../../../scripts/get-outputs.sh dev
```

Then point a CNAME for your domain at the ALB, and load the dashboards with
`GRAFANA_URL=... GRAFANA_API_KEY=... ./scripts/import-dashboards.sh`.

| | dev | prod |
|---|---|---|
| NAT gateways | 1 shared | 1 per AZ |
| Grafana tasks | 1–2 | 2–6 |
| Database | single-AZ `db.t4g.micro` | Multi-AZ `db.t4g.small`, 14-day backups |
| Retention (logs / metrics / traces) | 7 / 30 / 3 days | 90 / 395 / 30 days |
| Deletion protection | off | on |

Collectors in the VPC send to the endpoints printed by `get-outputs.sh`
(`mimir.<project>-<env>.internal:9009` and so on).

---

## Repository layout

```
terraform/
├── bootstrap/              State bucket (run once per account)
├── environments/
│   ├── dev/                Small, cheap, disposable
│   └── prod/               HA, longer retention, deletion protection
└── modules/
    ├── stack/              Wires everything together; ALB; Grafana admin secret
    ├── networking/         VPC, subnets, NAT, S3 endpoint, security groups, flow logs
    ├── monitoring/         KMS key, S3 buckets, CloudTrail, EventBridge security alerts
    ├── iam/                Per-service task roles, execution role, flow-log role
    ├── database/           RDS PostgreSQL for Grafana
    └── ecs/                Cluster, Cloud Map, Grafana, Loki, Mimir, Tempo (+ config templates)
docker/docker-compose.yml   Local stack
alloy/                      Log and trace collection (Grafana Alloy)
prometheus/                 Scrape config and alert rules
alertmanager/               Alert routing (Slack, PagerDuty)
loki/ mimir/ tempo/         Local configs
grafana/                    Datasource and dashboard provisioning, dashboards
scripts/                    healthcheck, get-outputs, import/backup dashboards, rotate-secrets
docs/
├── architecture/           Overview and data flows
├── runbooks/               Incident response, disaster recovery, scaling
└── security/               Threat model, SOC 2 mapping, hardening checklist
```

---

## How it's tested

Every push and pull request runs [CI](.github/workflows/ci.yml):

1. **Terraform:** `fmt -check` and `validate` for the bootstrap and both environments
2. **Component configs:** each checked by its own tool: `promtool` (Prometheus config and rules),
   `amtool` (Alertmanager), `alloy fmt`, `loki -verify-config` for the local and the rendered ECS
   configs; the rendered Mimir and Tempo ECS configs are started to prove they parse; `shellcheck` on every script
3. **End to end:** starts the full local stack and checks that every service is ready, Grafana can reach
   each datasource, dashboards and alert rules are loaded, and that **metrics reach Mimir, container logs
   reach Loki, and a test trace sent through Alloy reaches Tempo**

`terraform plan` and `apply` need an AWS account and are not part of CI.

---

## Known limitations

- Mimir, Loki and Tempo run as one task each (monolithic mode). Fine for moderate volumes; see
  [`docs/runbooks/scaling.md`](docs/runbooks/scaling.md) for moving to microservices mode.
- Traffic between services inside the VPC is not TLS-encrypted.
- Telemetry ingest inside the VPC is unauthenticated (single tenant).
- Grafana OSS has no audit log (an Enterprise feature); request logs and metrics stand in for it.

---

## Licence

[MIT](LICENSE)

---

*Built by [Roger Robertson](https://linkedin.com/in/robertsonroger), Senior Solutions Architect with experience deploying secure cloud infrastructure in regulated enterprise environments.*
