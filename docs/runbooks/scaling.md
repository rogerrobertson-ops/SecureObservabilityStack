# Scaling Runbook

The AWS deployment runs Mimir, Loki and Tempo in **monolithic mode**: one ECS task each, running
every internal component in one process, with S3 as the durable store. That keeps operations simple
and costs low, and it handles moderate volumes. This runbook covers how far that goes and what to
change when it isn't enough.

---

## Signs you need to scale

Watch the **Observability Stack Health** dashboard and the ECS service metrics in CloudWatch.

| Signal | Likely cause | First step |
|--------|-------------|-----------|
| Task CPU above 80% for long periods | Ingest or query load | Raise `*_cpu` / `*_memory` |
| Task memory near the limit, or tasks OOM-killed | Too many active series (Mimir) or streams (Loki) | Raise memory; check label cardinality |
| Ingestion rejected with 429 "rate limit" errors | Hitting the per-tenant limits | Raise the limits in the config templates |
| Dashboards slow; queries time out | Query load competing with ingest | Split reads from writes (microservices mode) |
| A task restart loses recent data | Single instance with a local WAL | Microservices mode with replication |

## Step 1: scale up (vertical)

Change the sizes in `terraform/environments/<env>/main.tf` and apply. Fargate allows up to
16 vCPU and 120 GB of memory per task.

```hcl
mimir_cpu    = 4096
mimir_memory = 16384
```

The backends deploy with `minimum_healthy_percent = 0`, so expect a short gap in ingest while
the task is replaced. Collectors buffer and retry, so little or no data is lost.

## Step 2: raise limits

The ingestion and series limits are in `terraform/modules/ecs/templates/*.yaml.tftpl`:

- Mimir: `ingestion_rate`, `ingestion_burst_size`, `max_global_series_per_user`
- Loki: `ingestion_rate_mb`, `ingestion_burst_size_mb`, `max_label_names_per_series`

Raise them in steps and watch memory. Hitting a series limit usually means a label with
unbounded values (user IDs, request IDs, full URLs); fixing the label is better than raising the limit.

## Step 3: scale out (microservices mode)

When one task is no longer enough, or when a restart must not lose data, run each backend's
components as separate ECS services:

| Backend | Write path | Read path | Background |
|---------|-----------|-----------|------------|
| Mimir | distributor, ingester (×3, replication factor 3) | query-frontend, querier, store-gateway | compactor |
| Loki | distributor, ingester (×3) | query-frontend, querier | compactor, index gateway |
| Tempo | distributor, ingester (×3) | query-frontend, querier | compactor, metrics-generator |

What changes:

1. One ECS service per component, each started with `-target=<component>` and the same config file.
2. Memberlist for the hash rings: set `memberlist.join_members` to a Cloud Map name that resolves to
   all tasks, and allow port 7946 between them in the data-plane security group.
3. Replication: `replication_factor: 3` for ingesters, spread across AZs.
4. Point collectors at the distributors and Grafana at the query-frontends, both through Cloud Map.

Grafana Labs' own Helm charts (`mimir-distributed`, `loki`, `tempo-distributed`) are a useful
reference for component settings, even when deploying on ECS.

## Grafana

Grafana is stateless (its state is in RDS) and already autoscales on CPU between
`grafana_desired_count` and `grafana_max_count`. If you run Grafana-managed alerts with more than
one task, configure unified alerting high availability (`GF_UNIFIED_ALERTING_HA_PEERS`) so alerts
aren't sent twice, or keep alerting in Prometheus/Mimir and Alertmanager as this stack does.

## Database

Grafana's database load is light. If it becomes a bottleneck, move up an instance class
(`db_instance_class`); storage grows automatically up to 100 GB.
