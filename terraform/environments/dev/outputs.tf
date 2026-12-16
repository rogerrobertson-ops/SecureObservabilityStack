output "grafana_url" {
  description = "Grafana URL"
  value       = module.stack.grafana_url
}

output "alb_dns_name" {
  description = "Point a CNAME (or Route 53 alias) for domain_name at this"
  value       = module.stack.alb_dns_name
}

output "grafana_admin_secret_arn" {
  description = "Secrets Manager secret with the Grafana admin login"
  value       = module.stack.grafana_admin_secret_arn
}

output "aws_region" {
  description = "Region the stack runs in"
  value       = module.stack.aws_region
}

output "ecs_cluster_name" {
  description = "ECS cluster name"
  value       = module.stack.ecs_cluster_name
}

output "ecs_services" {
  description = "ECS service names"
  value       = module.stack.ecs_services
}

output "ingest_endpoints" {
  description = "Where collectors inside the VPC send telemetry"
  value       = module.stack.ingest_endpoints
}

output "buckets" {
  description = "S3 bucket names"
  value       = module.stack.buckets
}

output "security_alerts_topic_arn" {
  description = "SNS topic for security event alerts"
  value       = module.stack.security_alerts_topic_arn
}
