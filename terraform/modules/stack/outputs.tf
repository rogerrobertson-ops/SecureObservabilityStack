# terraform/modules/stack/outputs.tf

output "grafana_url" {
  description = "Grafana URL"
  value       = "https://${var.domain_name}"
}

output "alb_dns_name" {
  description = "Point a CNAME (or Route 53 alias) for domain_name at this"
  value       = aws_lb.grafana.dns_name
}

output "grafana_admin_secret_arn" {
  description = "Secrets Manager secret with the Grafana admin login"
  value       = aws_secretsmanager_secret.grafana_admin.arn
}

output "aws_region" {
  description = "Region the stack runs in"
  value       = var.aws_region
}

output "ecs_cluster_name" {
  description = "ECS cluster name"
  value       = module.ecs.cluster_name
}

output "ecs_services" {
  description = "ECS service names by component"
  value       = module.ecs.service_names
}

output "ingest_endpoints" {
  description = "Where collectors inside the VPC send metrics, logs and traces"
  value       = module.ecs.ingest_endpoints
}

output "buckets" {
  description = "S3 bucket names"
  value = {
    mimir      = module.monitoring.mimir_bucket_id
    loki       = module.monitoring.loki_bucket_id
    tempo      = module.monitoring.tempo_bucket_id
    cloudtrail = module.monitoring.trail_bucket_id
    alb_logs   = module.monitoring.alb_logs_bucket_id
  }
}

output "kms_key_arn" {
  description = "Customer managed KMS key used across the stack"
  value       = module.monitoring.kms_key_arn
}

output "security_alerts_topic_arn" {
  description = "SNS topic for security event alerts; subscribe a pager, chat or email"
  value       = module.monitoring.security_alerts_topic_arn
}
