# terraform/environments/dev/main.tf
# Development: smallest sizes, one NAT gateway, single-AZ database, short retention,
# and no deletion protection so the environment can be torn down freely.

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = merge({
      Project     = "secure-observability-stack"
      Environment = "dev"
      ManagedBy   = "terraform"
      Repository  = "github.com/rogerrobertson-ops/SecureObservabilityStack"
    }, var.extra_tags)
  }
}

module "stack" {
  source = "../../modules/stack"

  project            = "obs-stack"
  environment        = "dev"
  aws_region         = var.aws_region
  vpc_cidr           = "10.10.0.0/16"
  availability_zones = var.availability_zones
  single_nat_gateway = true

  domain_name           = var.domain_name
  acm_certificate_arn   = var.acm_certificate_arn
  allowed_ingress_cidrs = var.allowed_ingress_cidrs

  loki_retention_days      = 7
  mimir_retention_days     = 30
  tempo_retention_days     = 3
  audit_log_retention_days = 90

  grafana_desired_count = 1
  grafana_max_count     = 2
  grafana_cpu           = 256
  grafana_memory        = 512
  loki_cpu              = 512
  loki_memory           = 1024
  mimir_cpu             = 512
  mimir_memory          = 2048
  tempo_cpu             = 512
  tempo_memory          = 1024

  db_instance_class   = "db.t4g.micro"
  db_multi_az         = false
  deletion_protection = false

  security_alert_email = var.security_alert_email
  oidc                 = var.oidc
  smtp                 = var.smtp
}
