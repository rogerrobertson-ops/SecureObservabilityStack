# terraform/modules/iam/variables.tf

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
  description = "AWS account ID"
  type        = string
}

variable "kms_key_arn" {
  description = "ARN of the stack's KMS key"
  type        = string
}

variable "mimir_bucket_arn" {
  description = "ARN of the Mimir bucket"
  type        = string
}

variable "loki_bucket_arn" {
  description = "ARN of the Loki bucket"
  type        = string
}

variable "tempo_bucket_arn" {
  description = "ARN of the Tempo bucket"
  type        = string
}

variable "flow_log_group_arn" {
  description = "ARN of the CloudWatch log group that receives VPC Flow Logs"
  type        = string
}

variable "additional_secret_arns" {
  description = "Secrets outside the <project>-<environment>/ prefix that tasks need, e.g. the RDS-managed password"
  type        = list(string)
  default     = []
}

variable "tags" {
  description = "Tags applied to all resources in this module"
  type        = map(string)
  default     = {}
}
