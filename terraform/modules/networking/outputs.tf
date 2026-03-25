# terraform/modules/networking/outputs.tf

output "vpc_id" {
  description = "ID of the created VPC"
  value       = aws_vpc.main.id
}

output "public_subnet_ids" {
  description = "IDs of public subnets (ALB only)"
  value       = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  description = "IDs of private subnets (all ECS tasks)"
  value       = aws_subnet.private[*].id
}

output "alb_security_group_id" {
  description = "Security group ID for the Application Load Balancer"
  value       = aws_security_group.alb.id
}

output "grafana_security_group_id" {
  description = "Security group ID for Grafana ECS tasks"
  value       = aws_security_group.grafana.id
}

output "data_plane_security_group_id" {
  description = "Security group ID for Mimir, Loki, and Tempo ECS tasks"
  value       = aws_security_group.data_plane.id
}

output "vpc_cidr" {
  description = "CIDR block of the VPC"
  value       = aws_vpc.main.cidr_block
}
