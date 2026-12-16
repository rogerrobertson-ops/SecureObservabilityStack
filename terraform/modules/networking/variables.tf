# terraform/modules/networking/variables.tf

variable "project" {
  description = "Project name, used as a prefix for resource names"
  type        = string
}

variable "environment" {
  description = "Environment name (dev, prod)"
  type        = string
}

variable "aws_region" {
  description = "AWS region, used for the S3 gateway endpoint service name"
  type        = string
}

variable "vpc_cidr" {
  description = "CIDR block for the VPC"
  type        = string
  default     = "10.10.0.0/16"
}

variable "availability_zones" {
  description = "Availability zones to use. At least two for the ALB and database subnet group."
  type        = list(string)

  validation {
    condition     = length(var.availability_zones) >= 2
    error_message = "At least two availability zones are required."
  }
}

variable "single_nat_gateway" {
  description = "Use one shared NAT gateway instead of one per AZ (cheaper, less resilient)"
  type        = bool
  default     = false
}

variable "allowed_ingress_cidrs" {
  description = "CIDR ranges allowed to reach the Grafana load balancer"
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "flow_log_role_arn" {
  description = "IAM role ARN that VPC Flow Logs use to write to CloudWatch Logs"
  type        = string
}

variable "flow_log_group_arn" {
  description = "CloudWatch log group ARN for VPC Flow Logs"
  type        = string
}

variable "tags" {
  description = "Tags applied to all resources in this module"
  type        = map(string)
  default     = {}
}
