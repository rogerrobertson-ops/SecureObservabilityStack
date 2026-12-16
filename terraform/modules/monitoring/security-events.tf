# terraform/modules/monitoring/security-events.tf
# AWS-native detection of security-relevant changes, delivered to an encrypted SNS topic.
# EventBridge matches CloudTrail management events in this region in near real time.

resource "aws_sns_topic" "security_alerts" {
  name              = "${local.name_prefix}-security-alerts"
  kms_master_key_id = aws_kms_key.observability.arn
  tags              = var.tags
}

data "aws_iam_policy_document" "security_alerts_topic" {
  statement {
    sid       = "AllowEventBridgePublish"
    actions   = ["sns:Publish"]
    resources = [aws_sns_topic.security_alerts.arn]
    principals {
      type        = "Service"
      identifiers = ["events.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.aws_account_id]
    }
  }
}

resource "aws_sns_topic_policy" "security_alerts" {
  arn    = aws_sns_topic.security_alerts.arn
  policy = data.aws_iam_policy_document.security_alerts_topic.json
}

resource "aws_sns_topic_subscription" "security_email" {
  count     = var.security_alert_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.security_alerts.arn
  protocol  = "email"
  endpoint  = var.security_alert_email
}

locals {
  security_event_rules = {
    # Someone tries to disable or destroy the encryption key: all telemetry would become unreadable
    kms-key-disable-or-delete = {
      description = "KMS key disabled or scheduled for deletion"
      pattern = {
        source        = ["aws.kms"]
        "detail-type" = ["AWS API Call via CloudTrail"]
        detail = {
          eventSource = ["kms.amazonaws.com"]
          eventName   = ["DisableKey", "ScheduleKeyDeletion", "PutKeyPolicy"]
        }
      }
    }

    # Attempts to blind the audit trail
    cloudtrail-tampering = {
      description = "CloudTrail logging stopped, deleted or changed"
      pattern = {
        source        = ["aws.cloudtrail"]
        "detail-type" = ["AWS API Call via CloudTrail"]
        detail = {
          eventSource = ["cloudtrail.amazonaws.com"]
          eventName   = ["StopLogging", "DeleteTrail", "UpdateTrail", "PutEventSelectors"]
        }
      }
    }

    # Changes to who can read the telemetry or audit buckets
    bucket-policy-change = {
      description = "Bucket policy or public access block changed on an observability bucket"
      pattern = {
        source        = ["aws.s3"]
        "detail-type" = ["AWS API Call via CloudTrail"]
        detail = {
          eventSource = ["s3.amazonaws.com"]
          eventName = [
            "PutBucketPolicy", "DeleteBucketPolicy",
            "PutBucketPublicAccessBlock", "DeleteBucketPublicAccessBlock",
            "PutBucketObjectLockConfiguration",
          ]
          requestParameters = {
            bucketName = concat(values(local.kms_buckets), [aws_s3_bucket.alb_logs.id])
          }
        }
      }
    }

    # Repeated access-denied errors on write calls often mean probing or a misconfigured role
    access-denied = {
      description = "AWS API call denied (AccessDenied / UnauthorizedOperation)"
      pattern = {
        "detail-type" = ["AWS API Call via CloudTrail"]
        detail = {
          errorCode = ["AccessDenied", "UnauthorizedOperation", "Client.UnauthorizedOperation"]
        }
      }
    }
  }
}

resource "aws_cloudwatch_event_rule" "security" {
  for_each      = local.security_event_rules
  name          = "${local.name_prefix}-${each.key}"
  description   = each.value.description
  event_pattern = jsonencode(each.value.pattern)
  tags          = var.tags
}

resource "aws_cloudwatch_event_target" "security" {
  for_each  = local.security_event_rules
  rule      = aws_cloudwatch_event_rule.security[each.key].name
  target_id = "sns"
  arn       = aws_sns_topic.security_alerts.arn
}
