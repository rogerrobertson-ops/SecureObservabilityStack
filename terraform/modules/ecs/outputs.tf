# terraform/modules/ecs/outputs.tf

output "cluster_name" {
  description = "ECS cluster name"
  value       = aws_ecs_cluster.main.name
}

output "service_names" {
  description = "ECS service names by component"
  value = merge(
    { grafana = aws_ecs_service.grafana.name },
    { for key, service in aws_ecs_service.backend : key => service.name },
  )
}

output "service_discovery_namespace" {
  description = "Private DNS namespace where Loki, Mimir and Tempo are registered"
  value       = aws_service_discovery_private_dns_namespace.main.name
}

output "ingest_endpoints" {
  description = "Endpoints that collectors inside the VPC push telemetry to"
  value = {
    metrics_remote_write = "${local.mimir_url}/api/v1/push"
    logs_push            = "${local.loki_url}/loki/api/v1/push"
    traces_otlp_grpc     = "tempo.${local.namespace}:4317"
    traces_otlp_http     = "http://tempo.${local.namespace}:4318"
  }
}
