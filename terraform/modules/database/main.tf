# terraform/modules/database/main.tf
# PostgreSQL for Grafana's own state (users, folders, alert state, UI-created dashboards).
# Keeping this in RDS makes Grafana tasks stateless, so several can run behind the ALB.
# The master password is generated and rotated by RDS in Secrets Manager; Terraform never sees it.

locals {
  name_prefix = "${var.project}-${var.environment}"
}

resource "aws_db_subnet_group" "grafana" {
  name       = "${local.name_prefix}-grafana"
  subnet_ids = var.private_subnet_ids
  tags       = var.tags
}

resource "aws_db_instance" "grafana" {
  identifier     = "${local.name_prefix}-grafana"
  engine         = "postgres"
  engine_version = var.engine_version
  instance_class = var.instance_class

  db_name  = "grafana"
  username = "grafana"

  manage_master_user_password   = true
  master_user_secret_kms_key_id = var.kms_key_arn

  allocated_storage     = 20
  max_allocated_storage = 100
  storage_type          = "gp3"
  storage_encrypted     = true
  kms_key_id            = var.kms_key_arn

  db_subnet_group_name   = aws_db_subnet_group.grafana.name
  vpc_security_group_ids = [var.security_group_id]
  publicly_accessible    = false
  multi_az               = var.multi_az

  backup_retention_period    = var.backup_retention_days
  copy_tags_to_snapshot      = true
  auto_minor_version_upgrade = true
  deletion_protection        = var.deletion_protection
  skip_final_snapshot        = !var.deletion_protection
  final_snapshot_identifier  = var.deletion_protection ? "${local.name_prefix}-grafana-final" : null

  enabled_cloudwatch_logs_exports = ["postgresql"]

  tags = var.tags
}
