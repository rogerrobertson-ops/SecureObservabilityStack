# terraform/modules/monitoring/main.tf
# Security foundation: KMS key, S3 storage, CloudTrail audit trail.
# Deployed before everything else; other modules use its key and bucket ARNs.

locals {
  name_prefix = "${var.project}-${var.environment}"
  # Bucket names are global, so include the account ID to avoid collisions
  bucket_prefix = "${local.name_prefix}-${var.aws_account_id}"

  telemetry_buckets = {
    mimir = "${local.bucket_prefix}-mimir"
    loki  = "${local.bucket_prefix}-loki"
    tempo = "${local.bucket_prefix}-tempo"
  }
  # Every bucket encrypted with the customer managed key (ALB logs are separate: ELB can only write SSE-S3)
  kms_buckets = merge(local.telemetry_buckets, { trail = "${local.bucket_prefix}-cloudtrail" })

  trail_name = "${local.name_prefix}-trail"
  trail_arn  = "arn:aws:cloudtrail:${var.aws_region}:${var.aws_account_id}:trail/${local.trail_name}"
}

# ── KMS customer managed key ──────────────────────────────────────────────────
# One key for telemetry storage, CloudTrail, CloudWatch Logs, Secrets Manager, RDS and SNS.
# Automatic annual rotation. IAM policies on each role decide who may use it; the key policy
# delegates to IAM and adds the AWS service principals that need it.

resource "aws_kms_key" "observability" {
  description             = "${local.name_prefix} observability stack encryption key"
  deletion_window_in_days = 30
  enable_key_rotation     = true
  policy                  = data.aws_iam_policy_document.kms_key_policy.json

  tags = merge(var.tags, {
    Name    = "${local.name_prefix}-observability-key"
    Purpose = "observability-encryption"
  })
}

resource "aws_kms_alias" "observability" {
  name          = "alias/${local.name_prefix}-observability"
  target_key_id = aws_kms_key.observability.key_id
}

data "aws_iam_policy_document" "kms_key_policy" {
  # Lets IAM policies in this account grant use of the key (the standard key administration pattern)
  statement {
    sid       = "EnableIAMPolicies"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.aws_account_id}:root"]
    }
  }

  statement {
    sid       = "CloudTrailEncryptLogs"
    actions   = ["kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringLike"
      variable = "kms:EncryptionContext:aws:cloudtrail:arn"
      values   = ["arn:aws:cloudtrail:*:${var.aws_account_id}:trail/*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.trail_arn]
    }
  }

  statement {
    sid       = "CloudTrailDescribeKey"
    actions   = ["kms:DescribeKey"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
  }

  # Encrypted CloudWatch log groups (ECS container logs, VPC flow logs)
  statement {
    sid = "CloudWatchLogs"
    actions = [
      "kms:Encrypt*",
      "kms:Decrypt*",
      "kms:ReEncrypt*",
      "kms:GenerateDataKey*",
      "kms:Describe*",
    ]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["logs.${var.aws_region}.amazonaws.com"]
    }
    condition {
      test     = "ArnLike"
      variable = "kms:EncryptionContext:aws:logs:arn"
      values   = ["arn:aws:logs:${var.aws_region}:${var.aws_account_id}:log-group:*"]
    }
  }

  # EventBridge publishing security events to the encrypted SNS topic
  statement {
    sid       = "EventBridgeToEncryptedSNS"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
  }
}

# ── S3 buckets ────────────────────────────────────────────────────────────────

resource "aws_s3_bucket" "observability" {
  for_each = local.kms_buckets
  bucket   = each.value

  # Object Lock can only be switched on when a bucket is created
  object_lock_enabled = each.key == "trail"

  tags = merge(var.tags, { Name = each.value, Purpose = each.key })
}

resource "aws_s3_bucket_public_access_block" "observability" {
  for_each = local.kms_buckets
  bucket   = aws_s3_bucket.observability[each.key].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "observability" {
  for_each = local.kms_buckets
  bucket   = aws_s3_bucket.observability[each.key].id
  rule {
    object_ownership = "BucketOwnerEnforced" # ACLs disabled
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "observability" {
  for_each = local.kms_buckets
  bucket   = aws_s3_bucket.observability[each.key].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.observability.arn
    }
    bucket_key_enabled = true # far fewer KMS requests, lower cost
  }
}

resource "aws_s3_bucket_versioning" "observability" {
  for_each = local.kms_buckets
  bucket   = aws_s3_bucket.observability[each.key].id

  versioning_configuration {
    status = "Enabled"
  }
}

# Telemetry tiering. Loki, Mimir and Tempo compactors delete data past retention themselves.
resource "aws_s3_bucket_lifecycle_configuration" "telemetry" {
  for_each = local.telemetry_buckets
  bucket   = aws_s3_bucket.observability[each.key].id

  rule {
    id     = "telemetry-tiering"
    status = "Enabled"

    filter {}

    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }

    transition {
      days          = 90
      storage_class = "GLACIER_IR" # instant retrieval, so queries over old data still work
    }

    noncurrent_version_expiration {
      noncurrent_days = 7
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.observability]
}

# CloudTrail bucket: Object Lock (WORM). In GOVERNANCE mode nobody can delete or overwrite
# log files for the retention period without the s3:BypassGovernanceRetention permission.
resource "aws_s3_bucket_object_lock_configuration" "trail" {
  bucket = aws_s3_bucket.observability["trail"].id

  rule {
    default_retention {
      mode = "GOVERNANCE"
      days = var.audit_log_retention_days
    }
  }

  depends_on = [aws_s3_bucket_versioning.observability]
}

# ── Bucket policies: TLS only, plus CloudTrail delivery on the trail bucket ───

data "aws_iam_policy_document" "telemetry_bucket" {
  for_each = local.telemetry_buckets

  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.observability[each.key].arn,
      "${aws_s3_bucket.observability[each.key].arn}/*",
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "telemetry" {
  for_each = local.telemetry_buckets
  bucket   = aws_s3_bucket.observability[each.key].id
  policy   = data.aws_iam_policy_document.telemetry_bucket[each.key].json

  depends_on = [aws_s3_bucket_public_access_block.observability]
}

data "aws_iam_policy_document" "trail_bucket" {
  statement {
    sid       = "AWSCloudTrailAclCheck"
    actions   = ["s3:GetBucketAcl"]
    resources = [aws_s3_bucket.observability["trail"].arn]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.trail_arn]
    }
  }

  statement {
    sid       = "AWSCloudTrailWrite"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.observability["trail"].arn}/AWSLogs/${var.aws_account_id}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.trail_arn]
    }
  }

  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.observability["trail"].arn,
      "${aws_s3_bucket.observability["trail"].arn}/*",
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "trail" {
  bucket = aws_s3_bucket.observability["trail"].id
  policy = data.aws_iam_policy_document.trail_bucket.json

  depends_on = [aws_s3_bucket_public_access_block.observability]
}

# ── ALB access log bucket ─────────────────────────────────────────────────────
# Elastic Load Balancing can only deliver to buckets encrypted with SSE-S3, so this
# bucket is separate from the KMS-encrypted ones.

data "aws_elb_service_account" "main" {}

resource "aws_s3_bucket" "alb_logs" {
  bucket = "${local.bucket_prefix}-alb-logs"
  tags   = merge(var.tags, { Name = "${local.bucket_prefix}-alb-logs", Purpose = "alb-access-logs" })
}

resource "aws_s3_bucket_public_access_block" "alb_logs" {
  bucket                  = aws_s3_bucket.alb_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "alb_logs" {
  bucket = aws_s3_bucket.alb_logs.id

  rule {
    id     = "expire-access-logs"
    status = "Enabled"
    filter {}
    expiration {
      days = var.alb_log_retention_days
    }
  }
}

data "aws_iam_policy_document" "alb_logs" {
  # Regions launched before August 2022 deliver from the regional ELB account...
  statement {
    sid       = "ELBAccountDelivery"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.alb_logs.arn}/alb/AWSLogs/${var.aws_account_id}/*"]
    principals {
      type        = "AWS"
      identifiers = [data.aws_elb_service_account.main.arn]
    }
  }

  # ...newer regions use the log delivery service principal
  statement {
    sid       = "ELBServiceDelivery"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.alb_logs.arn}/alb/AWSLogs/${var.aws_account_id}/*"]
    principals {
      type        = "Service"
      identifiers = ["logdelivery.elasticloadbalancing.amazonaws.com"]
    }
  }

  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.alb_logs.arn,
      "${aws_s3_bucket.alb_logs.arn}/*",
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "alb_logs" {
  bucket     = aws_s3_bucket.alb_logs.id
  policy     = data.aws_iam_policy_document.alb_logs.json
  depends_on = [aws_s3_bucket_public_access_block.alb_logs]
}

# ── CloudTrail ────────────────────────────────────────────────────────────────

resource "aws_cloudtrail" "main" {
  name                          = local.trail_name
  s3_bucket_name                = aws_s3_bucket.observability["trail"].id
  include_global_service_events = true
  is_multi_region_trail         = true # all regions, not just this one
  enable_log_file_validation    = true # digest files detect tampering
  kms_key_id                    = aws_kms_key.observability.arn

  event_selector {
    read_write_type           = "All"
    include_management_events = true

    # Data events: who read or wrote telemetry objects
    data_resource {
      type   = "AWS::S3::Object"
      values = [for key in keys(local.telemetry_buckets) : "${aws_s3_bucket.observability[key].arn}/"]
    }
  }

  tags = var.tags

  depends_on = [
    aws_s3_bucket_policy.trail,
    aws_s3_bucket_server_side_encryption_configuration.observability,
  ]
}
