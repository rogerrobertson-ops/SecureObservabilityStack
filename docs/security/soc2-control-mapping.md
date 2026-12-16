# SOC 2 Control Mapping

How the controls built into this stack support SOC 2 Trust Services Criteria. Use it as a starting
point for evidence collection; a SOC 2 report covers your organisation's processes as well as this code.

**Scope:** Security and Availability criteria, for the AWS deployment in `terraform/`
**Last reviewed:** 2026-12-16

---

## CC6: Logical and physical access

### CC6.1: Logical access security

| Requirement | How this stack meets it | Evidence |
|-------------|-------------------------|----------|
| Unique user identification | Grafana single sign-on through OpenID Connect (Okta, Microsoft Entra ID). Each person signs in with their own identity; the generated `admin` login is a break-glass account kept in Secrets Manager. | `oidc` settings in `terraform/environments/*/terraform.tfvars`; `GF_AUTH_GENERIC_OAUTH_*` in `terraform/modules/ecs/grafana.tf` |
| Multi-factor authentication | Enforced by the identity provider before it issues a token to Grafana. | IdP policy and audit logs |
| Least privilege for people | Grafana roles come from IdP groups through `role_attribute_path`. `ROLE_ATTRIBUTE_STRICT` refuses sign-in to anyone without a mapped role; anonymous access and self sign-up are off. | `terraform/modules/ecs/grafana.tf` |
| Least privilege for services | One IAM task role per service. Grafana's role has no AWS permissions; Mimir, Loki and Tempo can each reach only their own bucket, and use the KMS key only through S3. | `terraform/modules/iam/main.tf` |
| No long-lived credentials | Tasks get temporary credentials from the ECS task role. Database and admin passwords are injected from Secrets Manager, never written into task definitions. | `terraform/modules/iam/`, `secrets` in `terraform/modules/ecs/grafana.tf` |

### CC6.3: Access removal

| Requirement | How this stack meets it |
|-------------|-------------------------|
| Timely removal | Disabling someone in the identity provider ends their Grafana access at their next sign-in or token refresh. |
| Credential rotation | The RDS master password is generated and rotated by RDS in Secrets Manager. `scripts/rotate-secrets.sh` rotates Grafana service-account tokens (90-day cycle recommended), creating the new token before revoking the old. |

### CC6.6 and CC6.7: Network access and transmission

| Requirement | How this stack meets it | Evidence |
|-------------|-------------------------|----------|
| Encryption in transit (external) | ALB accepts TLS 1.2 and 1.3 only (`ELBSecurityPolicy-TLS13-1-2-2021-06`); HTTP is redirected to HTTPS. Grafana sets secure, SameSite=strict cookies and HSTS. | `terraform/modules/stack/alb.tf` |
| Encryption in transit (AWS) | Every bucket policy denies requests not made over TLS. The database requires SSL from Grafana. | `terraform/modules/monitoring/main.tf`, `GF_DATABASE_SSL_MODE` |
| Network segmentation | Only the ALB is public. Grafana, Mimir, Loki, Tempo and the database run in private subnets with no public IPs. Security groups allow only the flows the stack needs; the VPC's default security group allows nothing. | `terraform/modules/networking/main.tf` |
| Restricting who can connect | `allowed_ingress_cidrs` limits the ALB to known ranges, such as a corporate VPN. | `terraform/environments/*/terraform.tfvars` |
| Network logging | VPC Flow Logs for all traffic, in a KMS-encrypted CloudWatch log group. ALB access logs in S3. | `terraform/modules/stack/main.tf`, `terraform/modules/monitoring/main.tf` |

---

## CC7: System operations

### CC7.2: Monitoring for anomalies and security events

| Requirement | How this stack meets it | Evidence |
|-------------|-------------------------|----------|
| AWS activity logging | Multi-region CloudTrail with management events and S3 data events on the telemetry buckets. | `aws_cloudtrail.main` |
| Detection of security-relevant changes | EventBridge rules alert through an encrypted SNS topic when the KMS key is disabled or scheduled for deletion, when CloudTrail is stopped or changed, when an observability bucket's policy or public access block changes, and on AccessDenied errors. | `terraform/modules/monitoring/security-events.tf` |
| Grafana access monitoring | Grafana logs every request (router logging); Alloy ships the logs to Loki. The "Grafana Access & Security" dashboard shows denied (401/403) requests and changes to users, teams, permissions and datasources. Alerts fire on login-attempt spikes and new user accounts. | `grafana/dashboards/grafana-access-security.json`, `prometheus/rules/security-alerts.yml` |
| Log integrity | CloudTrail log file validation (signed digests). CloudTrail logs in an S3 bucket with Object Lock in GOVERNANCE mode for `audit_log_retention_days` (365 in prod). | `terraform/modules/monitoring/main.tf` |
| Log retention | Loki 90 days, Mimir 13 months, Tempo 30 days in prod; enforced by each compactor. ALB access logs 90 days. | `terraform/environments/prod/main.tf` |

---

## CC8: Change management

### CC8.1: Infrastructure changes

| Requirement | How this stack meets it |
|-------------|-------------------------|
| Infrastructure as code | Every AWS resource is defined in Terraform. State is versioned and encrypted in S3 with native locking (`terraform/bootstrap`). |
| Automated checks before merge | CI runs `terraform fmt` and `terraform validate`, checks every component config with its own tool (promtool, amtool, Loki, Alloy), and starts the full stack in containers to test metrics, logs and traces end to end. |
| Review | Changes go through pull requests; apply after a reviewed `terraform plan`. |
| Audit trail | Git history for intent; CloudTrail for what changed in AWS. |
| Safe rollout | ECS deployment circuit breaker rolls back failed deployments automatically. |

---

## A1: Availability

### A1.2: Availability monitoring and recovery

| Requirement | How this stack meets it | Evidence |
|-------------|-------------------------|----------|
| Monitoring the monitoring | "Observability Stack Health" dashboard; alerts when a target is down or Loki/Mimir stop receiving data. | `grafana/dashboards/stack-health.json`, `prometheus/rules/security-alerts.yml` |
| Service-level alerting | Multi-window error-budget burn-rate alerts for any service exposing `http_requests_total`. | `prometheus/rules/security-alerts.yml` |
| Alert routing | Critical alerts page through PagerDuty; warnings go to Slack; security alerts have their own channel. | `alertmanager/alertmanager.yml` |
| Resilience | In prod: at least two Grafana tasks across AZs, Multi-AZ database, NAT gateway per AZ. | `terraform/environments/prod/main.tf` |
| Backup and recovery | S3 versioning on every bucket; RDS automated backups (14 days in prod) and final snapshot on deletion; deletion protection on the ALB and database. | `docs/runbooks/disaster-recovery.md` |

---

## Encryption summary

| Data | At rest | In transit |
|------|---------|-----------|
| Metrics, logs, traces (S3) | Customer managed KMS key, S3 bucket keys | TLS enforced by bucket policy |
| CloudTrail logs (S3) | Customer managed KMS key | TLS enforced by bucket policy |
| Grafana database (RDS) | Customer managed KMS key | TLS required by Grafana |
| Secrets (Secrets Manager) | Customer managed KMS key | TLS |
| Container and flow logs (CloudWatch) | Customer managed KMS key | TLS |
| Security alerts (SNS) | Customer managed KMS key | TLS |
| ALB access logs (S3) | SSE-S3 (the only option Elastic Load Balancing supports) | TLS enforced by bucket policy |
| Traffic inside the VPC (Grafana ↔ Mimir/Loki/Tempo, collectors → backends) | n/a | Plain HTTP inside private subnets; see gaps |

---

## Known gaps

| Gap | Why | Option |
|-----|-----|--------|
| No TLS between services inside the VPC | Keeps the stack simple; traffic never leaves private subnets and security groups restrict it. | ECS Service Connect with TLS, or a service mesh, if your policy requires encryption everywhere. |
| No dedicated Grafana audit log | Audit logging is a Grafana Enterprise feature. This stack uses request logs and metrics instead (CC7.2 above). | Grafana Enterprise or Grafana Cloud. |
| Single instance each of Mimir, Loki and Tempo | Monolithic mode; a task restart loses up to a few minutes of not-yet-flushed data held in its WAL. | Microservices mode with replication; see `docs/runbooks/scaling.md`. |
| No AWS WAF on the ALB | Not included by default. | Attach an AWS WAF web ACL with the AWS managed rule groups; see `docs/security/threat-model.md`. |
| HIPAA, PCI DSS, ISO 27001 | Not mapped. | Contributions welcome; follow this document's format. |
