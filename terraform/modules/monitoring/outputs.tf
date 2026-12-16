# terraform/modules/monitoring/outputs.tf

output "kms_key_arn" {
  description = "ARN of the customer managed KMS key"
  value       = aws_kms_key.observability.arn
}

output "mimir_bucket_id" {
  description = "Mimir metrics bucket name"
  value       = aws_s3_bucket.observability["mimir"].id
}

output "mimir_bucket_arn" {
  description = "Mimir metrics bucket ARN"
  value       = aws_s3_bucket.observability["mimir"].arn
}

output "loki_bucket_id" {
  description = "Loki logs bucket name"
  value       = aws_s3_bucket.observability["loki"].id
}

output "loki_bucket_arn" {
  description = "Loki logs bucket ARN"
  value       = aws_s3_bucket.observability["loki"].arn
}

output "tempo_bucket_id" {
  description = "Tempo traces bucket name"
  value       = aws_s3_bucket.observability["tempo"].id
}

output "tempo_bucket_arn" {
  description = "Tempo traces bucket ARN"
  value       = aws_s3_bucket.observability["tempo"].arn
}

output "trail_bucket_id" {
  description = "CloudTrail bucket name (Object Lock enabled)"
  value       = aws_s3_bucket.observability["trail"].id
}

output "alb_logs_bucket_id" {
  description = "ALB access log bucket name"
  value       = aws_s3_bucket.alb_logs.id
}

output "alb_logs_bucket_policy_id" {
  description = "ID of the ALB log bucket policy, so the ALB can depend on it"
  value       = aws_s3_bucket_policy.alb_logs.id
}

output "cloudtrail_arn" {
  description = "ARN of the CloudTrail trail"
  value       = aws_cloudtrail.main.arn
}

output "security_alerts_topic_arn" {
  description = "SNS topic that receives security event alerts"
  value       = aws_sns_topic.security_alerts.arn
}
