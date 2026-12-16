# Site-specific settings. Sizing and retention for this environment are set in main.tf.

variable "aws_region" {
  description = "AWS region"
  type        = string
  default     = "eu-north-1"
}

variable "availability_zones" {
  description = "Availability zones (at least two)"
  type        = list(string)
  default     = ["eu-north-1a", "eu-north-1b"]
}

variable "domain_name" {
  description = "Host name Grafana is served on"
  type        = string
}

variable "acm_certificate_arn" {
  description = "ACM certificate for domain_name, in aws_region"
  type        = string
}

variable "allowed_ingress_cidrs" {
  description = "CIDR ranges allowed to reach Grafana"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "security_alert_email" {
  description = "Email subscribed to security event alerts (empty to skip)"
  type        = string
  default     = ""
}

variable "oidc" {
  description = "Grafana single sign-on through OpenID Connect"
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
  description = "Outbound email for Grafana"
  type = object({
    enabled             = bool
    host                = optional(string, "")
    user                = optional(string, "")
    from_address        = optional(string, "")
    password_secret_arn = optional(string, "")
  })
  default = { enabled = false }
}

variable "extra_tags" {
  description = "Additional tags for every resource, e.g. CostCentre or Owner"
  type        = map(string)
  default     = {}
}
