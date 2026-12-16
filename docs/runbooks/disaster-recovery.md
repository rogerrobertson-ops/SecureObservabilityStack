# Disaster Recovery Runbook

**RTO target:** 4 hours (full stack restoration)
**RPO target:** 1 hour (maximum data loss window)

---

## Architecture overview

All stateful data lives in S3 with versioning enabled. ECS Fargate tasks are stateless — they can be recreated at any time. Grafana's state (dashboards, users, alert rules) is stored in:

1. **Provisioned dashboards** — JSON in this git repo (zero data loss)
2. **Grafana PostgreSQL (RDS)** — users, folders, UI-created dashboards, alert state. Automated backups (7 days dev, 14 days prod); Multi-AZ in prod
3. **S3 (Mimir)** — metrics data, last 90 days
4. **S3 (Loki)** — log data, last 90 days
5. **S3 (Tempo)** — trace data, last 14 days

S3 versioning means any accidental deletion or corruption can be recovered from the previous version within the retention window.

---

## Scenario 1: Single ECS task failure

**Detection:** ECS deployment circuit breaker fires. Alertmanager → PagerDuty.

**Recovery:** ECS automatically replaces failed tasks. No manual action required unless the replacement also fails.

```bash
# Verify replacement task is running
aws ecs describe-services \
  --cluster <cluster-name> \
  --services <service-name> \
  --query 'services[0].{desired:desiredCount,running:runningCount,pending:pendingCount}'

# If stuck in pending, check task failure reason
aws ecs describe-tasks \
  --cluster <cluster-name> \
  --tasks $(aws ecs list-tasks --cluster <cluster-name> --service-name <service> \
    --desired-status STOPPED --query 'taskArns[0]' --output text) \
  --query 'tasks[0].stoppedReason'
```

**Estimated recovery time:** < 5 minutes (automatic)

---

## Scenario 2: Full ECS cluster failure

**Cause:** AZ outage, cluster-level misconfiguration, runaway deployment.

```bash
# 1. Identify the failure scope
aws ecs list-services --cluster <cluster-name>
aws ecs describe-services --cluster <cluster-name> \
  --services grafana mimir loki tempo alertmanager

# 2. If deployment caused the failure — roll back to previous task definition
# Get previous revision number
aws ecs describe-task-definition --task-definition <name> \
  --query 'taskDefinition.revision'

# Roll back (replace N with previous revision)
aws ecs update-service \
  --cluster <cluster-name> \
  --service grafana \
  --task-definition ${local.name_prefix}-grafana:N

# 3. If cluster is completely broken — redeploy via Terraform
cd terraform/environments/prod
terraform apply -target=module.ecs
```

**Estimated recovery time:** 15–30 minutes

---

## Scenario 3: S3 data loss (accidental deletion or corruption)

S3 versioning is enabled on all buckets. Deleted objects have a delete marker — they are not permanently gone.

```bash
# List delete markers for a prefix
aws s3api list-object-versions \
  --bucket <bucket-name> \
  --prefix <prefix> \
  --query 'DeleteMarkers[?IsLatest==`true`].[Key,VersionId]' \
  --output text

# Remove delete marker to restore object
aws s3api delete-object \
  --bucket <bucket-name> \
  --key <object-key> \
  --version-id <delete-marker-version-id>
```

For bulk restoration (e.g. entire prefix deleted):

```bash
./scripts/restore-s3-prefix.sh --bucket <bucket> --prefix <prefix> --before <ISO8601-timestamp>
```

**Estimated recovery time:** Minutes for single objects. Hours for bulk restoration of large prefixes.

---

## Scenario 4: KMS key deleted or disabled

**This is the most severe scenario.** If the KMS CMK is deleted and the deletion window has passed, encrypted data is permanently unreadable.

**Prevention:**
- KMS key deletion requires a 14-day waiting period (`deletion_window_in_days = 14`)
- CloudTrail alert fires on `ScheduleKeyDeletion` API call → PagerDuty immediately

**Recovery (within deletion window):**

```bash
# Cancel a scheduled key deletion
aws kms cancel-key-deletion --key-id <key-id>

# Re-enable if key was disabled
aws kms enable-key --key-id <key-id>
```

**If deletion window has passed:** Data is unrecoverable. This is a catastrophic data loss event. Escalate immediately. Begin rebuilding from any unencrypted exports or cross-region replicas if they exist.

**Estimated recovery time:** Immediate if within window. Catastrophic if outside.

---

## Scenario 5: Full region outage

The stack is single-region by default. A full region outage means full observability loss until the region recovers.

**For organisations requiring cross-region DR:**

1. Deploy a second stack in a DR region using the same Terraform modules
2. Enable S3 Cross-Region Replication on Mimir, Loki, and Tempo buckets
3. Configure Route 53 health checks to failover Grafana's DNS to the DR region
4. Test failover quarterly

This is documented in `docs/architecture/overview.md` under "Scaling considerations" and is on the project roadmap.

---

## Post-recovery validation checklist

After any DR scenario, verify the stack is fully operational before closing the incident:

```bash
# Full healthcheck
./scripts/healthcheck.sh

# Verify metrics are flowing
curl -s "http://localhost:9009/api/v1/query?query=up" | jq '.data.result | length'

# Verify logs are flowing (should return recent entries)
curl -s "http://localhost:3100/loki/api/v1/query_range" \
  --data-urlencode 'query={container="grafana"}' \
  --data-urlencode "start=$(date -d '5 minutes ago' +%s)000000000" \
  --data-urlencode "end=$(date +%s)000000000" \
  | jq '.data.result | length'

# Verify alerts are routing (fire a test alert)
curl -X POST http://localhost:9093/api/v2/alerts \
  -H 'Content-Type: application/json' \
  -d '[{"labels":{"alertname":"TestAlert","severity":"info"},"annotations":{"summary":"DR test alert — safe to ignore"}}]'
```
