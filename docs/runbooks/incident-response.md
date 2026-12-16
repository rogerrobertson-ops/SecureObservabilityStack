# Incident Response Runbook

**Stack:** Secure Observability Stack (LGTM on AWS ECS)
**Owner:** Platform Engineering
**Review cadence:** Quarterly

---

## Severity definitions

| Severity | Definition | Response time | Examples |
|----------|-----------|---------------|---------|
| P1 — Critical | Total observability loss or security incident | Immediate (PagerDuty) | Grafana down, Loki ingest failure, suspected breach |
| P2 — High | Partial loss, degraded function | 30 min | Mimir query timeouts, Tempo ingest lag > 60s |
| P3 — Warning | Performance degradation, not user-impacting | 4 hours | Disk 80% on S3, alert delivery delay |
| P4 — Info | Trend requiring investigation | Next business day | Slow label cardinality growth |

---

## P1 — Grafana completely unavailable

**Symptoms:** Grafana returning 5xx / timeout. ALB health checks failing.

```bash
# 1. Check ECS service health
aws ecs describe-services \
  --cluster <cluster-name> \
  --services grafana \
  --query 'services[0].{desired:desiredCount,running:runningCount,pending:pendingCount}'

# 2. Check recent task failures
aws ecs describe-tasks \
  --cluster <cluster-name> \
  --tasks $(aws ecs list-tasks --cluster <cluster-name> --service-name grafana --query 'taskArns[]' --output text)

# 3. Pull recent logs
aws logs get-log-events \
  --log-group-name /ecs/<cluster-name>/grafana \
  --log-stream-name <latest-stream> \
  --limit 100

# 4. Force new deployment (restarts tasks)
aws ecs update-service \
  --cluster <cluster-name> \
  --service grafana \
  --force-new-deployment
```

**If still failing:** Check Secrets Manager — Grafana cannot start if it cannot read its DB password secret.

```bash
aws secretsmanager get-secret-value \
  --secret-id <env>/grafana/db-password \
  --query 'SecretString' \
  --output text
```

---

## P1 — Loki ingest failure (logs not arriving)

**Symptoms:** Log volume panels showing zero. Alloy reporting push errors (`docker compose logs alloy`, or the Alloy UI on port 12345).

```bash
# Check Loki health
curl -s http://loki:3100/ready
curl -s http://loki:3100/metrics | grep loki_ingester

# Check ingest rate
curl -s http://loki:3100/metrics | grep loki_distributor_bytes_received_total

# Check for rate limiting
curl -s http://loki:3100/metrics | grep loki_distributor_ingester_push_failed
```

**Common causes:**
- Loki hit ingestion rate limit → check `limits_config.ingestion_rate_mb` in `loki-config.yml`
- S3 bucket permissions changed → verify task role policy
- Disk full on WAL → check `/loki/wal` volume

---

## P1 — Security incident (suspected breach)

**Immediate actions (first 15 minutes):**

1. **Do not** delete or modify any logs — preserve evidence
2. Alert security team via dedicated channel
3. Identify the scope:

```bash
# Check Grafana access for anomalies: open the "Grafana Access & Security" dashboard, or in
# Grafana: Explore → Loki → query:
# {service="grafana"} | logfmt | status=~"401|403" | line_format "{{.t}} {{.method}} {{.path}} {{.status}} {{.remote_addr}}"
# Write calls to user, permission and datasource APIs:
# {service="grafana"} | logfmt | method=~"POST|PUT|PATCH|DELETE" | path=~"/api/(admin|teams|access-control|users|datasources).*"

# Check CloudTrail for unexpected API calls
aws cloudtrail lookup-events \
  --lookup-attributes AttributeKey=EventName,AttributeValue=AssumeRole \
  --start-time $(date -d '1 hour ago' --iso-8601=seconds) \
  --output json | jq '.Events[] | {time: .EventTime, user: .Username, source: .SourceIPAddress}'
```

4. If active intrusion suspected — isolate affected ECS tasks:

```bash
# Update security group to block all inbound (emergency isolation)
aws ec2 revoke-security-group-ingress \
  --group-id <sg-id> \
  --protocol all \
  --source-group <sg-id>
```

5. Rotate all credentials immediately via:

```bash
./scripts/rotate-secrets.sh --all --environment prod
```

---

## P2 — Mimir query timeouts

**Symptoms:** Grafana dashboards showing "timeout" errors. PromQL queries taking > 30s.

```bash
# Check Mimir query-frontend metrics
curl -s http://mimir:9009/metrics | grep cortex_query_frontend_queries

# Check active queries
curl -s http://mimir:9009/api/v1/query?query=up

# Identify expensive queries — check Grafana's query inspector
# In Grafana: any panel → Query Inspector → Query tab
```

**Common causes:**
- Dashboard with very long time range + high-cardinality query
- Recording rules not being used (raw metric queries at scale)
- Mimir ingester not keeping up — check `cortex_ingester_ingested_samples_total`

---

## Post-incident

All P1 and P2 incidents require a post-incident review within 48 hours. Use this template:

```markdown
## Incident Review — <date>

**Incident:** <brief description>
**Duration:** <start> → <end> (<total minutes>)
**Severity:** P1 / P2
**Impact:** <what was affected, how many users/systems>

### Timeline
- HH:MM — <event>
- HH:MM — <event>

### Root cause
<What actually went wrong>

### Contributing factors
<What made it worse or harder to detect>

### What went well
<Detection speed, runbook accuracy, comms>

### Action items
| Action | Owner | Due |
|--------|-------|-----|
| | | |
```
