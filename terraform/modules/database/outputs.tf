# terraform/modules/database/outputs.tf

output "address" {
  description = "Database host name"
  value       = aws_db_instance.grafana.address
}

output "port" {
  description = "Database port"
  value       = aws_db_instance.grafana.port
}

output "db_name" {
  description = "Database name"
  value       = aws_db_instance.grafana.db_name
}

output "master_user_secret_arn" {
  description = "Secrets Manager secret holding the RDS-managed username and password"
  value       = aws_db_instance.grafana.master_user_secret[0].secret_arn
}
