# terraform/modules/stack/main.tf
# The whole observability stack for one environment. environments/dev and environments/prod
# call this module with their own sizing; everything else is shared.

data "aws_caller_identity" "current" {}

locals {
  name_prefix = "${var.project}-${var.environment}"
  account_id  = data.aws_caller_identity.current.account_id
}

# ── Security foundation: KMS, S3, CloudTrail, security event alerts ───────────

module "monitoring" {
  source = "../monitoring"

  project                  = var.project
  environment              = var.environment
  aws_region               = var.aws_region
  aws_account_id           = local.account_id
  audit_log_retention_days = var.audit_log_retention_days
  security_alert_email     = var.security_alert_email
  tags                     = var.tags
}

# ── IAM ───────────────────────────────────────────────────────────────────────

module "iam" {
  source = "../iam"

  project            = var.project
  environment        = var.environment
  aws_region         = var.aws_region
  aws_account_id     = local.account_id
  kms_key_arn        = module.monitoring.kms_key_arn
  mimir_bucket_arn   = module.monitoring.mimir_bucket_arn
  loki_bucket_arn    = module.monitoring.loki_bucket_arn
  tempo_bucket_arn   = module.monitoring.tempo_bucket_arn
  flow_log_group_arn = aws_cloudwatch_log_group.vpc_flow_logs.arn

  # Secrets that live outside the "<project>-<environment>/" prefix
  additional_secret_arns = compact([
    module.database.master_user_secret_arn,
    var.oidc.enabled ? var.oidc.client_secret_arn : "",
    var.smtp.enabled ? var.smtp.password_secret_arn : "",
  ])

  tags = var.tags
}

# ── Networking ────────────────────────────────────────────────────────────────

resource "aws_cloudwatch_log_group" "vpc_flow_logs" {
  name              = "/vpc/${local.name_prefix}/flow-logs"
  retention_in_days = var.flow_log_retention_days
  kms_key_id        = module.monitoring.kms_key_arn
  tags              = var.tags
}

module "networking" {
  source = "../networking"

  project               = var.project
  environment           = var.environment
  aws_region            = var.aws_region
  vpc_cidr              = var.vpc_cidr
  availability_zones    = var.availability_zones
  single_nat_gateway    = var.single_nat_gateway
  allowed_ingress_cidrs = var.allowed_ingress_cidrs
  flow_log_role_arn     = module.iam.flow_log_role_arn
  flow_log_group_arn    = aws_cloudwatch_log_group.vpc_flow_logs.arn
  tags                  = var.tags
}

# ── Grafana database ──────────────────────────────────────────────────────────

module "database" {
  source = "../database"

  project               = var.project
  environment           = var.environment
  private_subnet_ids    = module.networking.private_subnet_ids
  security_group_id     = module.networking.database_security_group_id
  kms_key_arn           = module.monitoring.kms_key_arn
  instance_class        = var.db_instance_class
  multi_az              = var.db_multi_az
  backup_retention_days = var.db_backup_retention_days
  deletion_protection   = var.deletion_protection
  tags                  = var.tags
}

# ── Grafana admin password (generated, kept in Secrets Manager) ───────────────

resource "random_password" "grafana_admin" {
  length           = 32
  special          = true
  override_special = "-_.!#%"
}

resource "aws_secretsmanager_secret" "grafana_admin" {
  name                    = "${local.name_prefix}/grafana/admin-password"
  description             = "Grafana break-glass admin login. Day-to-day access is through SSO."
  kms_key_id              = module.monitoring.kms_key_arn
  recovery_window_in_days = 7
  tags                    = var.tags
}

resource "aws_secretsmanager_secret_version" "grafana_admin" {
  secret_id = aws_secretsmanager_secret.grafana_admin.id
  secret_string = jsonencode({
    username = "admin"
    password = random_password.grafana_admin.result
  })
}

# ── ECS services ──────────────────────────────────────────────────────────────

module "ecs" {
  source = "../ecs"

  project     = var.project
  environment = var.environment
  aws_region  = var.aws_region

  vpc_id                       = module.networking.vpc_id
  private_subnet_ids           = module.networking.private_subnet_ids
  grafana_security_group_id    = module.networking.grafana_security_group_id
  data_plane_security_group_id = module.networking.data_plane_security_group_id
  grafana_target_group_arn     = aws_lb_target_group.grafana.arn

  ecs_execution_role_arn = module.iam.ecs_execution_role_arn
  grafana_task_role_arn  = module.iam.grafana_task_role_arn
  loki_task_role_arn     = module.iam.loki_task_role_arn
  mimir_task_role_arn    = module.iam.mimir_task_role_arn
  tempo_task_role_arn    = module.iam.tempo_task_role_arn
  kms_key_arn            = module.monitoring.kms_key_arn

  loki_bucket          = module.monitoring.loki_bucket_id
  mimir_bucket         = module.monitoring.mimir_bucket_id
  tempo_bucket         = module.monitoring.tempo_bucket_id
  loki_retention_days  = var.loki_retention_days
  mimir_retention_days = var.mimir_retention_days
  tempo_retention_days = var.tempo_retention_days

  grafana_version = var.grafana_version
  loki_version    = var.loki_version
  mimir_version   = var.mimir_version
  tempo_version   = var.tempo_version

  grafana_cpu           = var.grafana_cpu
  grafana_memory        = var.grafana_memory
  grafana_desired_count = var.grafana_desired_count
  grafana_max_count     = var.grafana_max_count
  loki_cpu              = var.loki_cpu
  loki_memory           = var.loki_memory
  mimir_cpu             = var.mimir_cpu
  mimir_memory          = var.mimir_memory
  tempo_cpu             = var.tempo_cpu
  tempo_memory          = var.tempo_memory

  grafana_domain           = var.domain_name
  grafana_admin_secret_arn = aws_secretsmanager_secret.grafana_admin.arn
  database_address         = module.database.address
  database_port            = module.database.port
  database_name            = module.database.db_name
  database_secret_arn      = module.database.master_user_secret_arn
  oidc                     = var.oidc
  smtp                     = var.smtp

  tags = var.tags

  depends_on = [aws_secretsmanager_secret_version.grafana_admin]
}
