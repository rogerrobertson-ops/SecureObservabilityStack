# terraform/environments/prod/main.tf
# Production: NAT gateway per AZ, two Grafana tasks minimum, Multi-AZ database,
# longer retention and deletion protection on the ALB and database.

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = merge({
      Project     = "secure-observability-stack"
      Environment = "prod"
      ManagedBy   = "terraform"
      Repository  = "github.com/rogerrobertson-ops/SecureObservabilityStack"
    }, var.extra_tags)
  }
}

module "stack" {
  source = "../../modules/stack"

  project            = "obs-stack"
  environment        = "prod"
  aws_region         = var.aws_region
  vpc_cidr           = "10.20.0.0/16"
  availability_zones = var.availability_zones
  single_nat_gateway = false

  domain_name           = var.domain_name
  acm_certificate_arn   = var.acm_certificate_arn
  allowed_ingress_cidrs = var.allowed_ingress_cidrs

  loki_retention_days      = 90
  mimir_retention_days     = 395 # 13 months, for year-on-year comparisons
  tempo_retention_days     = 30
  audit_log_retention_days = 365

  grafana_desired_count = 2
  grafana_max_count     = 6
  grafana_cpu           = 1024
  grafana_memory        = 2048
  loki_cpu              = 2048
  loki_memory           = 4096
  mimir_cpu             = 2048
  mimir_memory          = 8192
  tempo_cpu             = 1024
  tempo_memory          = 4096

  db_instance_class        = "db.t4g.small"
  db_multi_az              = true
  db_backup_retention_days = 14
  deletion_protection      = true

  security_alert_email = var.security_alert_email
  oidc                 = var.oidc
  smtp                 = var.smtp
}
