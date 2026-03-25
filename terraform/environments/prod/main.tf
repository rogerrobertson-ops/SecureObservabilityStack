# terraform/environments/prod/main.tf
# Production environment — wires all modules together.
# Remote state in S3 with DynamoDB locking.

terraform {
  required_version = ">= 1.5"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.0"
    }
  }

  backend "s3" {
    bucket         = "YOUR_TERRAFORM_STATE_BUCKET"
    key            = "observability-stack/prod/terraform.tfstate"
    region         = "eu-north-1"
    encrypt        = true
    kms_key_id     = "alias/terraform-state"
    dynamodb_table = "terraform-state-lock"
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = var.tags
  }
}

data "aws_caller_identity" "current" {}

# ── Module: Monitoring foundation (KMS, S3, CloudTrail) ──────────────────────
# Deploy this first — other modules depend on KMS key and S3 bucket ARNs.

module "monitoring" {
  source = "../../modules/monitoring"

  project        = var.project
  environment    = var.environment
  aws_region     = var.aws_region
  aws_account_id = data.aws_caller_identity.current.account_id

  mimir_task_role_arn   = module.iam.mimir_task_role_arn
  loki_task_role_arn    = module.iam.loki_task_role_arn
  tempo_task_role_arn   = module.iam.tempo_task_role_arn
  grafana_task_role_arn = module.iam.grafana_task_role_arn

  tags = var.tags
}

# ── Module: Networking (VPC, subnets, security groups) ───────────────────────

module "networking" {
  source = "../../modules/networking"

  project            = var.project
  environment        = var.environment
  vpc_cidr           = var.vpc_cidr
  availability_zones = var.availability_zones
  flow_log_role_arn  = module.iam.flow_log_role_arn
  flow_log_group_arn = aws_cloudwatch_log_group.vpc_flow_logs.arn

  tags = var.tags
}

resource "aws_cloudwatch_log_group" "vpc_flow_logs" {
  name              = "/vpc/${var.project}-${var.environment}/flow-logs"
  retention_in_days = 30
  kms_key_id        = module.monitoring.kms_key_arn
  tags              = var.tags
}

# ── Module: IAM (per-service task roles) ─────────────────────────────────────

module "iam" {
  source = "../../modules/iam"

  project        = var.project
  environment    = var.environment
  aws_region     = var.aws_region
  aws_account_id = data.aws_caller_identity.current.account_id

  kms_key_arn      = module.monitoring.kms_key_arn
  mimir_bucket_arn = module.monitoring.mimir_bucket_arn
  loki_bucket_arn  = module.monitoring.loki_bucket_arn
  tempo_bucket_arn = module.monitoring.tempo_bucket_arn

  tags = var.tags
}

# ── ALB — Grafana frontend ────────────────────────────────────────────────────

resource "aws_lb" "grafana" {
  name               = "${var.project}-${var.environment}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [module.networking.alb_security_group_id]
  subnets            = module.networking.public_subnet_ids

  # Access logs for ALB → S3 (compliance)
  access_logs {
    bucket  = module.monitoring.loki_bucket_arn
    prefix  = "alb-access-logs"
    enabled = true
  }

  drop_invalid_header_fields = true   # Security: drop malformed headers
  enable_deletion_protection = true   # Prevent accidental deletion in prod

  tags = var.tags
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.grafana.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"   # TLS 1.2+ only
  certificate_arn   = var.acm_certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.grafana.arn
  }
}

resource "aws_lb_listener" "http_redirect" {
  load_balancer_arn = aws_lb.grafana.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }
}

resource "aws_lb_target_group" "grafana" {
  name        = "${var.project}-${var.environment}-grafana"
  port        = 3000
  protocol    = "HTTP"
  vpc_id      = module.networking.vpc_id
  target_type = "ip"    # Required for Fargate

  health_check {
    path                = "/api/health"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 10
    matcher             = "200"
  }

  tags = var.tags
}

# ── Module: ECS (cluster, task definitions, services) ────────────────────────

module "ecs" {
  source = "../../modules/ecs"

  project     = var.project
  environment = var.environment
  aws_region  = var.aws_region

  private_subnet_ids            = module.networking.private_subnet_ids
  grafana_security_group_id     = module.networking.grafana_security_group_id
  data_plane_security_group_id  = module.networking.data_plane_security_group_id
  grafana_target_group_arn      = aws_lb_target_group.grafana.arn

  ecs_execution_role_arn = module.iam.ecs_execution_role_arn
  grafana_task_role_arn  = module.iam.grafana_task_role_arn
  mimir_task_role_arn    = module.iam.mimir_task_role_arn
  loki_task_role_arn     = module.iam.loki_task_role_arn
  tempo_task_role_arn    = module.iam.tempo_task_role_arn

  kms_key_arn = module.monitoring.kms_key_arn

  grafana_version       = var.grafana_version
  loki_version          = var.loki_version
  mimir_version         = var.mimir_version
  tempo_version         = var.tempo_version

  grafana_domain         = var.domain_name
  grafana_desired_count  = 2    # HA: 2 tasks in prod, 1 in dev
  grafana_cpu            = var.grafana_cpu
  grafana_memory         = var.grafana_memory
  loki_cpu               = var.loki_cpu
  loki_memory            = var.loki_memory
  mimir_cpu              = var.mimir_cpu
  mimir_memory           = var.mimir_memory
  tempo_cpu              = var.tempo_cpu
  tempo_memory           = var.tempo_memory

  grafana_db_secret_arn    = var.grafana_db_secret_arn
  grafana_smtp_secret_arn  = var.grafana_smtp_secret_arn
  grafana_saml_key_secret_arn = var.grafana_saml_key_secret_arn

  saml_enabled          = var.grafana_saml_enabled
  saml_idp_metadata_url = var.grafana_saml_idp_metadata_url
  saml_admin_group      = var.saml_admin_group
  saml_editor_group     = var.saml_editor_group

  grafana_efs_id               = aws_efs_file_system.grafana.id
  grafana_efs_access_point_id  = aws_efs_access_point.grafana.id

  tags = var.tags
}

# ── EFS for Grafana persistent storage ───────────────────────────────────────
# Grafana's SQLite DB and plugins need persistent storage across task restarts.

resource "aws_efs_file_system" "grafana" {
  creation_token = "${var.project}-${var.environment}-grafana"
  encrypted      = true
  kms_key_id     = module.monitoring.kms_key_arn

  lifecycle_policy {
    transition_to_ia = "AFTER_14_DAYS"
  }

  tags = merge(var.tags, { Name = "${var.project}-${var.environment}-grafana-efs" })
}

resource "aws_efs_access_point" "grafana" {
  file_system_id = aws_efs_file_system.grafana.id

  posix_user {
    gid = 472
    uid = 472
  }

  root_directory {
    path = "/grafana"
    creation_info {
      owner_gid   = 472
      owner_uid   = 472
      permissions = "755"
    }
  }

  tags = var.tags
}

# ── Outputs ───────────────────────────────────────────────────────────────────

output "grafana_url" {
  description = "Grafana dashboard URL"
  value       = "https://${var.domain_name}"
}

output "alb_dns_name" {
  description = "ALB DNS name — create a CNAME to your domain_name"
  value       = aws_lb.grafana.dns_name
}

output "kms_key_arn" {
  description = "KMS key ARN used for all encryption"
  value       = module.monitoring.kms_key_arn
  sensitive   = true
}

output "mimir_bucket" {
  value = module.monitoring.mimir_bucket_id
}

output "loki_bucket" {
  value = module.monitoring.loki_bucket_id
}

output "tempo_bucket" {
  value = module.monitoring.tempo_bucket_id
}
