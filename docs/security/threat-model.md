# Threat Model

A STRIDE review of the AWS deployment in `terraform/`. An observability stack is a high-value
target: it sees logs and metrics from every system it watches, and attackers who reach it can both
read sensitive data and hide their tracks. The design starts from that assumption.

**Scope:** the AWS deployment (ALB, Grafana, Mimir, Loki, Tempo, RDS, S3, KMS, CloudTrail).
The local Docker Compose stack is for development and is out of scope.

---

## Assets

| Asset | Why it matters |
|-------|----------------|
| Telemetry in S3 (metrics, logs, traces) | Logs can contain personal data, tokens or internal details; metrics reveal system behaviour |
| CloudTrail audit logs | Evidence for investigations and audits; attackers want them gone |
| Grafana | The window onto all telemetry, and the place users sign in |
| Grafana database | Users, permissions, service-account tokens, dashboards |
| KMS key | Losing or disabling it makes all encrypted data unreadable |
| Secrets (admin password, DB credentials, OIDC client secret) | Direct access to Grafana or its database |

## Trust boundaries

1. **Internet → ALB.** The only public entry point.
2. **ALB → Grafana.** Private subnets; Grafana's security group accepts only the ALB.
3. **Workloads in the VPC → Mimir, Loki, Tempo.** Telemetry ingest from anywhere in the VPC CIDR.
4. **Grafana → backends and database.** Inside private subnets.
5. **ECS tasks → AWS APIs.** Through each service's own IAM task role.
6. **People → AWS account.** Operators with IAM access, the strongest position.

---

## STRIDE analysis

### Spoofing

| Threat | Mitigation | Status |
|--------|-----------|--------|
| Someone signs in to Grafana as another user | OIDC single sign-on with MFA at the identity provider; PKCE; no anonymous access; self sign-up off | ✅ |
| Stolen or guessed admin password | Generated 32-character password in Secrets Manager; login-attempt spike alert; restrict the ALB with `allowed_ingress_cidrs` | ✅ |
| A workload pushes telemetry pretending to be another service | Not prevented: ingest is unauthenticated inside the VPC (single tenant) | ⚠️ Accepted. Enable multi-tenancy with an authenticating gateway if teams must be isolated |

### Tampering

| Threat | Mitigation | Status |
|--------|-----------|--------|
| Audit logs altered or deleted to hide activity | CloudTrail log file validation; S3 Object Lock (GOVERNANCE) on the trail bucket; EventBridge alert when CloudTrail is stopped or changed | ✅ |
| Telemetry objects deleted or overwritten | Versioning on all buckets; each service's role reaches only its own bucket; S3 data events in CloudTrail | ✅ |
| Bucket policy loosened to allow outside access | Public access blocks; EventBridge alert on any bucket policy or public access block change | ✅ |
| Infrastructure changed outside review | Terraform with PR review and CI; CloudTrail records every API call | ✅ |

### Repudiation

| Threat | Mitigation | Status |
|--------|-----------|--------|
| A user denies changing permissions or datasources | Grafana request log (method, path, user, address) in Loki; "Grafana Access & Security" dashboard | ✅ Partial: Grafana OSS logs requests, not full audit events (Enterprise feature) |
| An operator denies an AWS change | Multi-region CloudTrail with validated, immutable log files | ✅ |

### Information disclosure

| Threat | Mitigation | Status |
|--------|-----------|--------|
| Telemetry read from S3 by an outsider | Private buckets, TLS-only policies, KMS encryption; Grafana's role has no S3 access at all | ✅ |
| Data read over the network | TLS 1.2+ at the ALB, TLS to S3 and RDS; private subnets and tight security groups | ✅ Inside the VPC, service-to-service traffic is plain HTTP; see gaps |
| Secrets exposed in task definitions or console | Secrets injected by the ECS agent from Secrets Manager; never in environment variables | ✅ |
| Sensitive data in logs | Not controllable by the stack itself | ⚠️ Redact at the source, or add an Alloy `stage.replace` rule for known patterns |
| Terraform state leaks the admin password | State bucket is private, encrypted and TLS-only (`terraform/bootstrap`) | ✅ Treat state access as admin access |

### Denial of service

| Threat | Mitigation | Status |
|--------|-----------|--------|
| A noisy service floods ingest | Per-tenant ingestion rate and series limits in Loki and Mimir | ✅ |
| Internet traffic overwhelms Grafana | ALB, Grafana autoscaling, `allowed_ingress_cidrs` | ✅ Partial: add AWS WAF rate-based rules for public exposure |
| KMS key disabled or deleted | 30-day deletion window; EventBridge alert on DisableKey and ScheduleKeyDeletion | ✅ |
| Expensive queries exhaust a backend | `max_entries_limit_per_query` in Loki; single-instance backends are a limit | ⚠️ Move to microservices mode for large volumes (`docs/runbooks/scaling.md`) |

### Elevation of privilege

| Threat | Mitigation | Status |
|--------|-----------|--------|
| A Grafana viewer becomes admin | Roles come only from IdP groups (`role_attribute_path`, strict mode); alert on new accounts; changes to permission APIs shown on the security dashboard | ✅ |
| A compromised container reaches other AWS resources | Per-service task roles scoped to one bucket each; KMS use only through S3; no ECS Exec; read-only root filesystems; non-root users | ✅ |
| Container escape to the host | Fargate runs each task in its own micro-VM | ✅ |
| Probing for permissions with a stolen credential | EventBridge alert on AccessDenied errors | ✅ |

---

## Recommended additions for production

1. **AWS WAF** on the ALB with the AWS managed Core and Known Bad Inputs rule groups and a rate-based rule.
2. **Restrict `allowed_ingress_cidrs`** to your VPN or office ranges unless Grafana must be public.
3. **Subscribe the security SNS topic** to your on-call tool, not just email.
4. **GuardDuty and Security Hub** at the account level, if not already enabled.
5. **Encrypt traffic inside the VPC** with ECS Service Connect TLS if policy requires encryption everywhere.
6. **Review the threat model** whenever a trust boundary changes, for example when adding multi-tenancy or a second region.
