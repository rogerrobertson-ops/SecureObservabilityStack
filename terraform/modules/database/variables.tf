# terraform/modules/database/variables.tf

variable "project" {
  description = "Project name, used as a prefix for resource names"
  type        = string
}

variable "environment" {
  description = "Environment name (dev, prod)"
  type        = string
}

variable "private_subnet_ids" {
  description = "Private subnets for the database subnet group (at least two AZs)"
  type        = list(string)
}

variable "security_group_id" {
  description = "Security group for the database"
  type        = string
}

variable "kms_key_arn" {
  description = "KMS key for storage encryption and the managed master password secret"
  type        = string
}

variable "engine_version" {
  description = "PostgreSQL major version"
  type        = string
  default     = "17"
}

variable "instance_class" {
  description = "RDS instance class"
  type        = string
  default     = "db.t4g.micro"
}

variable "multi_az" {
  description = "Run a standby in a second AZ"
  type        = bool
  default     = false
}

variable "backup_retention_days" {
  description = "Automated backup retention, in days"
  type        = number
  default     = 7
}

variable "deletion_protection" {
  description = "Protect the database from deletion and take a final snapshot if it is removed"
  type        = bool
  default     = true
}

variable "tags" {
  description = "Tags applied to all resources in this module"
  type        = map(string)
  default     = {}
}
