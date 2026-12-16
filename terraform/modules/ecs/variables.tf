# terraform/modules/ecs/variables.tf

variable "project" {
  description = "Project name, used as a prefix for resource names"
  type        = string
}

variable "environment" {
  description = "Environment name (dev, prod)"
  type        = string
}

variable "aws_region" {
  description = "AWS region"
  type        = string
}

# ── Network ───────────────────────────────────────────────────────────────────

variable "vpc_id" {
  description = "VPC for the Cloud Map private DNS namespace"
  type        = string
}

variable "private_subnet_ids" {
  description = "Private subnets for all tasks"
  type        = list(string)
}

variable "grafana_security_group_id" {
  description = "Security group for Grafana tasks"
  type        = string
}

variable "data_plane_security_group_id" {
  description = "Security group for Loki, Mimir and Tempo tasks"
  type        = string
}

variable "grafana_target_group_arn" {
  description = "ALB target group that fronts Grafana"
  type        = string
}

# ── IAM and encryption ────────────────────────────────────────────────────────

variable "ecs_execution_role_arn" {
  description = "Shared ECS task execution role"
  type        = string
}

variable "grafana_task_role_arn" {
  description = "Grafana task role"
  type        = string
}

variable "loki_task_role_arn" {
  description = "Loki task role"
  type        = string
}

variable "mimir_task_role_arn" {
  description = "Mimir task role"
  type        = string
}

variable "tempo_task_role_arn" {
  description = "Tempo task role"
  type        = string
}

variable "kms_key_arn" {
  description = "KMS key for CloudWatch log group encryption"
  type        = string
}

# ── Storage ───────────────────────────────────────────────────────────────────

variable "loki_bucket" {
  description = "Loki bucket name"
  type        = string
}

variable "mimir_bucket" {
  description = "Mimir bucket name"
  type        = string
}

variable "tempo_bucket" {
  description = "Tempo bucket name"
  type        = string
}

variable "loki_retention_days" {
  description = "Log retention, in days"
  type        = number
}

variable "mimir_retention_days" {
  description = "Metric retention, in days"
  type        = number
}

variable "tempo_retention_days" {
  description = "Trace retention, in days"
  type        = number
}

variable "container_log_retention_days" {
  description = "Retention for the containers' own CloudWatch logs, in days"
  type        = number
  default     = 30
}

# ── Versions and sizing ───────────────────────────────────────────────────────

variable "grafana_version" {
  description = "grafana/grafana image tag"
  type        = string
}

variable "loki_version" {
  description = "grafana/loki image tag"
  type        = string
}

variable "mimir_version" {
  description = "grafana/mimir image tag"
  type        = string
}

variable "tempo_version" {
  description = "grafana/tempo image tag"
  type        = string
}

variable "grafana_cpu" {
  description = "Grafana task CPU units"
  type        = number
}

variable "grafana_memory" {
  description = "Grafana task memory (MiB)"
  type        = number
}

variable "grafana_desired_count" {
  description = "Minimum number of Grafana tasks"
  type        = number
}

variable "grafana_max_count" {
  description = "Maximum number of Grafana tasks under autoscaling"
  type        = number
}

variable "loki_cpu" {
  description = "Loki task CPU units"
  type        = number
}

variable "loki_memory" {
  description = "Loki task memory (MiB)"
  type        = number
}

variable "mimir_cpu" {
  description = "Mimir task CPU units"
  type        = number
}

variable "mimir_memory" {
  description = "Mimir task memory (MiB)"
  type        = number
}

variable "tempo_cpu" {
  description = "Tempo task CPU units"
  type        = number
}

variable "tempo_memory" {
  description = "Tempo task memory (MiB)"
  type        = number
}

# ── Grafana configuration ─────────────────────────────────────────────────────

variable "grafana_domain" {
  description = "Public host name for Grafana"
  type        = string
}

variable "grafana_admin_secret_arn" {
  description = "Secret holding JSON {\"username\",\"password\"} for the Grafana admin user"
  type        = string
}

variable "database_address" {
  description = "Grafana database host"
  type        = string
}

variable "database_port" {
  description = "Grafana database port"
  type        = number
}

variable "database_name" {
  description = "Grafana database name"
  type        = string
}

variable "database_secret_arn" {
  description = "Secret holding JSON {\"username\",\"password\"} for the database"
  type        = string
}

variable "oidc" {
  description = "Single sign-on through OpenID Connect (Okta, Microsoft Entra ID, Google...)"
  type = object({
    enabled             = bool
    name                = optional(string, "SSO")
    client_id           = optional(string, "")
    client_secret_arn   = optional(string, "")
    scopes              = optional(string, "openid profile email")
    auth_url            = optional(string, "")
    token_url           = optional(string, "")
    api_url             = optional(string, "")
    role_attribute_path = optional(string, "'Viewer'")
  })
  default = { enabled = false }
}

variable "smtp" {
  description = "Outbound email for Grafana alert notifications and invites"
  type = object({
    enabled             = bool
    host                = optional(string, "")
    user                = optional(string, "")
    from_address        = optional(string, "")
    password_secret_arn = optional(string, "")
  })
  default = { enabled = false }
}

variable "tags" {
  description = "Tags applied to all resources in this module"
  type        = map(string)
  default     = {}
}
