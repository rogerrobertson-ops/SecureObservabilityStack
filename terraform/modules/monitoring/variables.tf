# terraform/modules/monitoring/variables.tf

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

variable "aws_account_id" {
  description = "AWS account ID, used in policies and bucket names"
  type        = string
}

variable "audit_log_retention_days" {
  description = "Object Lock (WORM) retention for CloudTrail log files, in days"
  type        = number
  default     = 365
}

variable "alb_log_retention_days" {
  description = "How long to keep ALB access logs, in days"
  type        = number
  default     = 90
}

variable "security_alert_email" {
  description = "Email address subscribed to security alerts. Empty to skip; AWS sends a confirmation email."
  type        = string
  default     = ""
}

variable "tags" {
  description = "Tags applied to all resources in this module"
  type        = map(string)
  default     = {}
}
