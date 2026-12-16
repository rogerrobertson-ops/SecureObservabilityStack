# Security Hardening Checklist

Use this checklist when deploying to a new environment or performing a security review.
Check items off as you verify them — don't assume defaults are secure.

---

## Infrastructure

### Network
- [ ] All ECS tasks run in **private subnets** — no `assign_public_ip = true`
- [ ] ALB is the only resource with a public endpoint
- [ ] Security groups use **explicit allow rules only** — no `0.0.0.0/0` on egress except HTTPS (443)
- [ ] VPC Flow Logs are **enabled and shipping to CloudWatch**
- [ ] No peering connections or Transit Gateway attachments to untrusted accounts
- [ ] NACLs reviewed — ensure they don't accidentally override security group rules

### Encryption
- [ ] KMS CMK rotation is **enabled** (`enable_key_rotation = true`)
- [ ] All S3 buckets have **SSE-KMS** encryption enforced (not SSE-S3)
- [ ] `bucket_key_enabled = true` on all buckets (reduces KMS costs without weakening encryption)
- [ ] All S3 buckets have **public access block** enabled on all four settings
- [ ] TLS 1.2+ enforced on ALB listener (`ELBSecurityPolicy-TLS13-1-2-2021-06`)
- [ ] HTTP → HTTPS redirect configured on port 80
- [ ] `aws:SecureTransport = false` Deny condition in all bucket policies

### Secrets
- [ ] No secrets in ECS task definition `environment` array — use `secrets` (Secrets Manager) only
- [ ] No `.env` files or secrets in the git repository
- [ ] `terraform.tfvars` is in `.gitignore` and not committed
- [ ] Grafana `GF_SECURITY_ADMIN_PASSWORD` is not `admin` or `changeme` in any environment
- [ ] SMTP and webhook credentials are separate Secrets Manager entries (not a shared config blob)
- [ ] API keys rotated on schedule — see `scripts/rotate-secrets.sh`

---

## IAM

- [ ] Each ECS service has its **own task role** (no shared task role across services)
- [ ] No IAM policies with `Action: "*"` or `Resource: "*"` — verify with:
  ```bash
  aws iam list-policies --scope Local --query 'Policies[].PolicyName' --output text | \
  xargs -I{} aws iam get-policy-version \
    --policy-arn $(aws iam list-policies --scope Local --query "Policies[?PolicyName=='{}'].Arn" --output text) \
    --version-id $(aws iam list-policy-versions --policy-arn ... --query 'Versions[?IsDefaultVersion].VersionId' --output text) \
    --query 'PolicyVersion.Document' | grep -E '"[*]"'
  ```
- [ ] `kms:ViaService` condition on all KMS Decrypt permissions
- [ ] ECS execution role only has permissions needed to pull images and read secrets
- [ ] `enable_execute_command = false` on all ECS services in production
- [ ] No IAM users with programmatic access keys (use roles only)

---

## Grafana

- [ ] `GF_AUTH_ANONYMOUS_ENABLED = false`
- [ ] `GF_USERS_ALLOW_SIGN_UP = false`
- [ ] `GF_SECURITY_DISABLE_GRAVATAR = true`
- [ ] `GF_SECURITY_COOKIE_SECURE = true` (requires HTTPS)
- [ ] `GF_ANALYTICS_REPORTING_ENABLED = false`
- [ ] `GF_ANALYTICS_CHECK_FOR_UPDATES = false`
- [ ] SSO (OpenID Connect) is the normal login method in production; the generated `admin` account is break-glass only and its password stays in Secrets Manager
- [ ] Default role for new SSO users is **Viewer** (not Editor or Admin)
- [ ] Admin access requires explicit AD group membership
- [ ] Grafana router logging is on and Alloy is shipping Grafana's logs to Loki (the "Grafana Access & Security" dashboard shows data)
- [ ] Datasource credentials use **least-privilege read-only** service accounts
- [ ] Datasource configs are **not editable** by dashboard editors (`editable: false` in provisioning)
- [ ] No dashboards expose raw infrastructure credentials in their query text

---

## Observability stack

- [ ] Loki `max_label_names_per_series` is set to a reasonable limit (≤ 15 for most workloads)
- [ ] Mimir `max_global_series_per_user` is set (prevents runaway cardinality)
- [ ] S3 lifecycle rules configured — data transitions to STANDARD_IA and then GLACIER_IR
- [ ] Retention periods documented and match compliance requirements
- [ ] CloudTrail S3 bucket has **Object Lock (WORM)** enabled
- [ ] CloudTrail log file validation enabled (`enable_log_file_validation = true`)

---

## Alerting

- [ ] P1 security alerts (brute force, KMS deletion) route to **PagerDuty** (not just Slack)
- [ ] Alertmanager webhook URLs are environment variables from Secrets Manager (not hardcoded)
- [ ] Each receiver uses a **separate credential** (separate Slack webhook per channel)
- [ ] Alert inhibition rules prevent Slack flood when PagerDuty is already paging
- [ ] Alert routing has been tested — fire a test alert and verify delivery

---

## Access review (quarterly)

- [ ] Review AD groups mapped to Grafana Admin/Editor roles — remove stale members
- [ ] Review ECS task role policies — any permissions that are no longer needed?
- [ ] Review Secrets Manager — any secrets that can be deleted?
- [ ] Review S3 bucket policies — any cross-account access that's no longer needed?
- [ ] Review CloudTrail — any unexpected API call patterns in the last 90 days?
- [ ] Rotate all long-lived API keys: `./scripts/rotate-secrets.sh --all`
