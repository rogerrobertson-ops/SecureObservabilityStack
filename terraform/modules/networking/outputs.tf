# terraform/modules/networking/outputs.tf

output "vpc_id" {
  description = "ID of the VPC"
  value       = aws_vpc.main.id
}

output "vpc_cidr" {
  description = "CIDR block of the VPC"
  value       = aws_vpc.main.cidr_block
}

output "public_subnet_ids" {
  description = "Public subnet IDs (ALB and NAT gateways only)"
  value       = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  description = "Private subnet IDs (ECS tasks and database)"
  value       = aws_subnet.private[*].id
}

output "alb_security_group_id" {
  description = "Security group for the Application Load Balancer"
  value       = aws_security_group.alb.id
}

output "grafana_security_group_id" {
  description = "Security group for Grafana tasks"
  value       = aws_security_group.grafana.id
}

output "data_plane_security_group_id" {
  description = "Security group for Mimir, Loki and Tempo tasks"
  value       = aws_security_group.data_plane.id
}

output "database_security_group_id" {
  description = "Security group for the Grafana PostgreSQL database"
  value       = aws_security_group.database.id
}
