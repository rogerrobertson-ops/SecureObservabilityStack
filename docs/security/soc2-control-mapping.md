# SOC2 Control Mapping

This document maps SOC2 Trust Services Criteria to specific controls implemented in this stack. Intended as evidence documentation for auditors and compliance teams.

**Framework:** SOC2 Type II (Security, Availability)
**Last reviewed:** 2026-01-01

---

## CC6 — Logical and Physical Access Controls

### CC6.1 — Logical access security measures

| Control requirement | Implementation | Evidence location |
|--------------------|----------------|-------------------|
| Unique user identification | Grafana SSO — each user authenticates with their corporate IdP identity. No shared credentials. | Grafana audit log → Loki (`{app="grafana"} \|= "logged in"`) |
| Multi-factor authentication | Enforced at IdP (Okta/Azure AD) before SAML assertion is issued to Grafana | IdP audit logs |
| Least-privilege access | Grafana RBAC: Viewer / Editor / Admin roles mapped to AD groups. Default role = Viewer. | `grafana/provisioning/` RBAC config |
| Access review | AD group membership controls Grafana access. Quarterly access review via IdP group audit. | IdP admin console |
| Service accounts | ECS task roles per service (no shared IAM users). See `terraform/modules/iam/`. | AWS IAM console |

### CC6.3 — Access removal

| Control requirement | Implementation |
|--------------------|----------------|
| Timely access removal | SSO integration means Grafana access is revoked when IdP account is disabled. No manual step required. |
| API key rotation | `scripts/rotate-secrets.sh` — rotates Grafana service account API keys via Secrets Manager. Recommended 90-day cycle. |

### CC6.6 — Logical access over network

| Control requirement | Implementation |
|--------------------|----------------|
| Encryption in transit | ALB terminates TLS 1.2+. Internal services communicate within VPC. mTLS option documented in `docs/architecture/data-flows.md`. |
| Network segmentation | Data plane (Mimir/Loki/Tempo) in private subnets. No public IP. Security groups enforce explicit allow-list. |
| VPC Flow Logs | All VPC traffic logged to CloudWatch. See `terraform/modules/networking/main.tf`. |

---

## CC7 — System Operations

### CC7.2 — System monitoring

| Control requirement | Implementation | Evidence location |
|--------------------|----------------|-------------------|
| Security event monitoring | Grafana audit log forwarded to Loki. CloudTrail captures all AWS API calls. | `grafana/dashboards/security-audit-log.json` |
| Alert on anomalous access | Alertmanager rule: >5 failed Grafana logins in 5 min → PagerDuty. | `prometheus/rules/security-alerts.yml` |
| Log retention | Loki retention: 90 days default. CloudTrail: S3 Object Lock (WORM) — adjust per requirement. | `loki/loki-config.yml` → `retention_period` |
| Log integrity | CloudTrail log file validation enabled. Loki logs in S3 with KMS encryption + versioning. | `terraform/modules/monitoring/` |

---

## CC8 — Change Management

### CC8.1 — Changes to infrastructure

| Control requirement | Implementation |
|--------------------|----------------|
| Infrastructure as code | All resources managed by Terraform. No manual console changes permitted in prod. |
| Change review | Terraform changes require PR review + `terraform plan` approval before apply. |
| Change audit trail | Git history + AWS CloudTrail (`UpdateService`, `CreateStack`, etc.) |
| Rollback capability | Terraform state enables rollback. ECS supports previous task definition rollback. |

---

## A1 — Availability

### A1.2 — Availability monitoring and alerting

| Control requirement | Implementation |
|--------------------|----------------|
| Uptime monitoring | SLO dashboard tracks error budget burn rate per service. | `grafana/dashboards/slo-tracker.json` |
| Alerting | Alertmanager routes availability alerts to PagerDuty (critical) and Slack (warning). | `alertmanager/alertmanager.yml` |
| Runbooks | Incident response and scaling runbooks linked from each alert. | `docs/runbooks/` |
| Backup / DR | S3 versioning on all storage buckets. Multi-AZ ECS deployment. See `docs/runbooks/disaster-recovery.md`. |

---

## Encryption summary

| Data category | At rest | In transit |
|--------------|---------|------------|
| Metrics (Mimir/S3) | KMS-managed CMK | HTTPS (S3 API) |
| Logs (Loki/S3) | KMS-managed CMK | HTTPS (S3 API) |
| Traces (Tempo/S3) | KMS-managed CMK | HTTPS (S3 API) |
| Secrets (Secrets Manager) | KMS-managed CMK | HTTPS |
| Grafana config | ECS environment injection from Secrets Manager | In-memory only |

---

## Gaps and exceptions

| Item | Status | Notes |
|------|--------|-------|
| mTLS internal service comms | Not implemented (local dev only) | Recommended for high-security prod: use AWS App Mesh or Linkerd |
| HIPAA / PCI-DSS | Not mapped | Additional controls required — see `docs/security/` for extension guide |
| Grafana database encryption | SQLite (local) / RDS (prod) | RDS encryption at rest enabled via `storage_encrypted = true` in Terraform |
