# terraform/modules/monitoring/main.tf
# CloudTrail audit logging, KMS key management, S3 storage buckets.
# This module is the security foundation — deploy it first.

locals {
  name_prefix = "${var.project}-${var.environment}"
}

# ── KMS Customer Managed Key ──────────────────────────────────────────────────
# Single CMK for all observability storage (Mimir, Loki, Tempo, Secrets Manager).
# Rotation enabled — AWS handles automatic annual rotation.

resource "aws_kms_key" "observability" {
  description             = "${local.name_prefix} observability stack encryption key"
  deletion_window_in_days = 14     # Safety window before permanent deletion
  enable_key_rotation     = true
  multi_region            = false  # Single-region; adjust for DR requirements

  policy = data.aws_iam_policy_document.kms_key_policy.json

  tags = merge(var.tags, {
    Name    = "${local.name_prefix}-observability-key"
    Purpose = "observability-storage-encryption"
  })
}

resource "aws_kms_alias" "observability" {
  name          = "alias/${local.name_prefix}-observability"
  target_key_id = aws_kms_key.observability.key_id
}

data "aws_iam_policy_document" "kms_key_policy" {
  # Root account: full key management
  statement {
    sid    = "RootAccountFullAccess"
    effect = "Allow"
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${var.aws_account_id}:root"]
    }
    actions   = ["kms:*"]
    resources = ["*"]
  }

  # ECS task roles: encrypt/decrypt for S3 and Secrets Manager only
  statement {
    sid    = "ECSTasksEncryptDecrypt"
    effect = "Allow"
    principals {
      type = "AWS"
      identifiers = [
        var.mimir_task_role_arn,
        var.loki_task_role_arn,
        var.tempo_task_role_arn,
        var.grafana_task_role_arn,
      ]
    }
    actions = [
      "kms:Decrypt",
      "kms:GenerateDataKey",
      "kms:DescribeKey"
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values = [
        "s3.${var.aws_region}.amazonaws.com",
        "secretsmanager.${var.aws_region}.amazonaws.com"
      ]
    }
  }

  # CloudTrail: encrypt trail logs
  statement {
    sid    = "CloudTrailEncrypt"
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    actions   = ["kms:GenerateDataKey*"]
    resources = ["*"]
    condition {
      test     = "StringLike"
      variable = "kms:EncryptionContext:aws:cloudtrail:arn"
      values   = ["arn:aws:cloudtrail:*:${var.aws_account_id}:trail/*"]
    }
  }
}

# ── S3 Buckets ────────────────────────────────────────────────────────────────

# Helper: enforce secure transport on all bucket policies
data "aws_iam_policy_document" "deny_non_https" {
  statement {
    sid    = "DenyNonHTTPS"
    effect = "Deny"
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    actions   = ["s3:*"]
    resources = ["*"]
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

locals {
  buckets = {
    mimir = "${local.name_prefix}-mimir-metrics"
    loki  = "${local.name_prefix}-loki-logs"
    tempo = "${local.name_prefix}-tempo-traces"
    trail = "${local.name_prefix}-cloudtrail"
  }
}

resource "aws_s3_bucket" "observability" {
  for_each = local.buckets
  bucket   = each.value
  tags     = merge(var.tags, { Purpose = each.key })
}

# Block all public access — no exceptions
resource "aws_s3_bucket_public_access_block" "observability" {
  for_each = local.buckets
  bucket   = aws_s3_bucket.observability[each.key].id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# KMS encryption on all buckets
resource "aws_s3_bucket_server_side_encryption_configuration" "observability" {
  for_each = local.buckets
  bucket   = aws_s3_bucket.observability[each.key].id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.observability.arn
    }
    bucket_key_enabled = true    # Reduces KMS API call costs significantly
  }
}

# Versioning — allows recovery from accidental deletes
resource "aws_s3_bucket_versioning" "observability" {
  for_each = local.buckets
  bucket   = aws_s3_bucket.observability[each.key].id

  versioning_configuration {
    status = "Enabled"
  }
}

# Lifecycle — transition old data to cheaper storage classes
resource "aws_s3_bucket_lifecycle_configuration" "telemetry" {
  for_each = { for k, v in local.buckets : k => v if k != "trail" }
  bucket   = aws_s3_bucket.observability[each.key].id

  rule {
    id     = "telemetry-tiering"
    status = "Enabled"

    transition {
      days          = 30
      storage_class = "STANDARD_IA"    # Infrequent access after 30 days
    }

    transition {
      days          = 90
      storage_class = "GLACIER_IR"     # Archive after 90 days
    }

    noncurrent_version_expiration {
      noncurrent_days = 7              # Clean up old versions quickly
    }
  }
}

# CloudTrail bucket: Object Lock (WORM) for immutable audit logs
resource "aws_s3_bucket_object_lock_configuration" "trail" {
  bucket = aws_s3_bucket.observability["trail"].id

  rule {
    default_retention {
      mode = "GOVERNANCE"
      days = 365    # 1 year immutable retention — adjust for compliance requirement
    }
  }
}

# ── CloudTrail ────────────────────────────────────────────────────────────────

resource "aws_cloudtrail" "main" {
  name                          = "${local.name_prefix}-trail"
  s3_bucket_name                = aws_s3_bucket.observability["trail"].id
  include_global_service_events = true
  is_multi_region_trail         = true     # Capture all regions, not just current
  enable_log_file_validation    = true     # Detect log tampering
  kms_key_id                    = aws_kms_key.observability.arn

  event_selector {
    read_write_type           = "All"
    include_management_events = true

    # Log S3 data events for all observability buckets
    data_resource {
      type = "AWS::S3::Object"
      values = [
        "${aws_s3_bucket.observability["mimir"].arn}/",
        "${aws_s3_bucket.observability["loki"].arn}/",
        "${aws_s3_bucket.observability["tempo"].arn}/",
      ]
    }
  }

  tags = var.tags

  depends_on = [
    aws_s3_bucket_policy.trail,
    aws_s3_bucket_public_access_block.observability,
  ]
}

# CloudTrail needs specific bucket policy to write to S3
resource "aws_s3_bucket_policy" "trail" {
  bucket = aws_s3_bucket.observability["trail"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "AWSCloudTrailAclCheck"
        Effect = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action   = "s3:GetBucketAcl"
        Resource = aws_s3_bucket.observability["trail"].arn
        Condition = {
          StringEquals = {
            "aws:SourceArn" = "arn:aws:cloudtrail:${var.aws_region}:${var.aws_account_id}:trail/${local.name_prefix}-trail"
          }
        }
      },
      {
        Sid    = "AWSCloudTrailWrite"
        Effect = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action   = "s3:PutObject"
        Resource = "${aws_s3_bucket.observability["trail"].arn}/AWSLogs/${var.aws_account_id}/*"
        Condition = {
          StringEquals = {
            "s3:x-amz-acl" = "bucket-owner-full-control"
            "aws:SourceArn" = "arn:aws:cloudtrail:${var.aws_region}:${var.aws_account_id}:trail/${local.name_prefix}-trail"
          }
        }
      },
      {
        Sid    = "DenyNonHTTPS"
        Effect = "Deny"
        Principal = "*"
        Action   = "s3:*"
        Resource = [
          aws_s3_bucket.observability["trail"].arn,
          "${aws_s3_bucket.observability["trail"].arn}/*"
        ]
        Condition = {
          Bool = { "aws:SecureTransport" = "false" }
        }
      }
    ]
  })
}
