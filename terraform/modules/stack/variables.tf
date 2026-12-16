# terraform/modules/stack/variables.tf

# ── Identity ──────────────────────────────────────────────────────────────────

variable "project" {
  description = "Project name, used as a prefix for every resource"
  type        = string
  default     = "obs-stack"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,20}$", var.project))
    error_message = "Use 2-21 lower-case letters, digits or hyphens, starting with a letter."
  }
}

variable "environment" {
  description = "Environment name"
  type        = string

  validation {
    condition     = contains(["dev", "staging", "prod"], var.environment)
    error_message = "environment must be dev, staging or prod."
  }
}

variable "aws_region" {
  description = "AWS region"
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource"
  type        = map(string)
  default     = {}
}

# ── Network and access ────────────────────────────────────────────────────────

variable "vpc_cidr" {
  description = "VPC CIDR block"
  type        = string
}

variable "availability_zones" {
  description = "Availability zones (at least two)"
  type        = list(string)
}

variable "single_nat_gateway" {
  description = "One shared NAT gateway instead of one per AZ"
  type        = bool
  default     = false
}

variable "domain_name" {
  description = "Host name Grafana is served on, e.g. observability.example.com"
  type        = string
}

variable "acm_certificate_arn" {
  description = "ACM certificate for domain_name, in the same region"
  type        = string
}

variable "allowed_ingress_cidrs" {
  description = "CIDR ranges allowed to reach Grafana (for example a corporate VPN range)"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

# ── Retention ─────────────────────────────────────────────────────────────────

variable "loki_retention_days" {
  description = "Log retention in Loki, in days"
  type        = number
  default     = 30
}

variable "mimir_retention_days" {
  description = "Metric retention in Mimir, in days"
  type        = number
  default     = 90
}

variable "tempo_retention_days" {
  description = "Trace retention in Tempo, in days"
  type        = number
  default     = 14
}

variable "audit_log_retention_days" {
  description = "Object Lock retention for CloudTrail logs, in days"
  type        = number
  default     = 365
}

variable "flow_log_retention_days" {
  description = "VPC flow log retention in CloudWatch, in days"
  type        = number
  default     = 30
}

# ── Versions (keep in step with docker/docker-compose.yml) ────────────────────

variable "grafana_version" {
  description = "grafana/grafana image tag"
  type        = string
  default     = "12.0.0"
}

variable "loki_version" {
  description = "grafana/loki image tag"
  type        = string
  default     = "3.5.0"
}

variable "mimir_version" {
  description = "grafana/mimir image tag"
  type        = string
  default     = "2.16.0"
}

variable "tempo_version" {
  description = "grafana/tempo image tag"
  type        = string
  default     = "2.7.2"
}

# ── Sizing ────────────────────────────────────────────────────────────────────

variable "grafana_cpu" {
  description = "Grafana task CPU units"
  type        = number
  default     = 512
}

variable "grafana_memory" {
  description = "Grafana task memory (MiB)"
  type        = number
  default     = 1024
}

variable "grafana_desired_count" {
  description = "Minimum Grafana tasks"
  type        = number
  default     = 1
}

variable "grafana_max_count" {
  description = "Maximum Grafana tasks under autoscaling"
  type        = number
  default     = 4
}

variable "loki_cpu" {
  description = "Loki task CPU units"
  type        = number
  default     = 1024
}

variable "loki_memory" {
  description = "Loki task memory (MiB)"
  type        = number
  default     = 2048
}

variable "mimir_cpu" {
  description = "Mimir task CPU units"
  type        = number
  default     = 1024
}

variable "mimir_memory" {
  description = "Mimir task memory (MiB)"
  type        = number
  default     = 4096
}

variable "tempo_cpu" {
  description = "Tempo task CPU units"
  type        = number
  default     = 1024
}

variable "tempo_memory" {
  description = "Tempo task memory (MiB)"
  type        = number
  default     = 2048
}

variable "db_instance_class" {
  description = "RDS instance class for Grafana's database"
  type        = string
  default     = "db.t4g.micro"
}

variable "db_multi_az" {
  description = "Run a standby database in a second AZ"
  type        = bool
  default     = false
}

variable "db_backup_retention_days" {
  description = "Database backup retention, in days"
  type        = number
  default     = 7
}

variable "deletion_protection" {
  description = "Protect the ALB and database from deletion (and keep a final DB snapshot)"
  type        = bool
  default     = true
}

# ── Integrations ──────────────────────────────────────────────────────────────

variable "security_alert_email" {
  description = "Email subscribed to security event alerts (empty to skip)"
  type        = string
  default     = ""
}

variable "oidc" {
  description = "Grafana single sign-on through OpenID Connect. See terraform.tfvars.example."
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

  validation {
    condition = !var.oidc.enabled || alltrue([
      var.oidc.client_id != "", var.oidc.client_secret_arn != "",
      var.oidc.auth_url != "", var.oidc.token_url != "", var.oidc.api_url != "",
    ])
    error_message = "With oidc.enabled, set client_id, client_secret_arn, auth_url, token_url and api_url."
  }
}

variable "smtp" {
  description = "Outbound email for Grafana"
  type = object({
    enabled             = bool
    host                = optional(string, "")
    user                = optional(string, "")
    from_address        = optional(string, "")
    password_secret_arn = optional(string, "")
  })
  default = { enabled = false }

  validation {
    condition     = !var.smtp.enabled || (var.smtp.host != "" && var.smtp.password_secret_arn != "")
    error_message = "With smtp.enabled, set host and password_secret_arn."
  }
}
