# terraform/modules/networking/variables.tf

variable "project" {
  description = "Project name, used as prefix for all resource names"
  type        = string
}

variable "environment" {
  description = "Environment name (dev, staging, prod)"
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
  default     = "10.10.0.0/16"
}

variable "availability_zones" {
  description = "List of AZs to deploy into. Minimum 2 for HA."
  type        = list(string)
}

variable "flow_log_role_arn" {
  description = "IAM role ARN for VPC Flow Logs to write to CloudWatch"
  type        = string
}

variable "flow_log_group_arn" {
  description = "CloudWatch Log Group ARN for VPC Flow Logs"
  type        = string
}

variable "tags" {
  description = "Tags applied to all resources in this module"
  type        = map(string)
  default     = {}
}
