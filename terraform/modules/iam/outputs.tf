# terraform/modules/iam/outputs.tf

output "grafana_task_role_arn" {
  description = "Grafana task role ARN"
  value       = aws_iam_role.grafana.arn
}

output "mimir_task_role_arn" {
  description = "Mimir task role ARN"
  value       = aws_iam_role.storage["mimir"].arn
}

output "loki_task_role_arn" {
  description = "Loki task role ARN"
  value       = aws_iam_role.storage["loki"].arn
}

output "tempo_task_role_arn" {
  description = "Tempo task role ARN"
  value       = aws_iam_role.storage["tempo"].arn
}

output "ecs_execution_role_arn" {
  description = "Shared ECS task execution role ARN"
  value       = aws_iam_role.ecs_execution.arn
}

output "flow_log_role_arn" {
  description = "Role that VPC Flow Logs assume"
  value       = aws_iam_role.flow_logs.arn
}
