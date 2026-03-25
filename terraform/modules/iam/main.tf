# terraform/modules/iam/main.tf
# Per-service ECS task roles following least-privilege principle.
# No service has broader S3, KMS, or Secrets Manager access than it needs.
# No long-lived credentials — all access via instance metadata (IMDS).

locals {
  name_prefix = "${var.project}-${var.environment}"
}

data "aws_iam_policy_document" "ecs_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

# ── Grafana task role ─────────────────────────────────────────────────────────
# Grafana needs: read Secrets Manager (DB password, SMTP, OIDC client secret)
# It does NOT need S3 — only Mimir/Loki/Tempo touch storage directly.

resource "aws_iam_role" "grafana" {
  name               = "${local.name_prefix}-grafana-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume_role.json
  tags               = var.tags
}

data "aws_iam_policy_document" "grafana" {
  statement {
    sid    = "ReadSecrets"
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret"
    ]
    resources = [
      "arn:aws:secretsmanager:${var.aws_region}:${var.aws_account_id}:secret:${local.name_prefix}/grafana/*"
    ]
  }

  statement {
    sid    = "DecryptSecrets"
    effect = "Allow"
    actions = [
      "kms:Decrypt",
      "kms:DescribeKey"
    ]
    resources = [var.kms_key_arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${var.aws_region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_policy" "grafana" {
  name   = "${local.name_prefix}-grafana-policy"
  policy = data.aws_iam_policy_document.grafana.json
  tags   = var.tags
}

resource "aws_iam_role_policy_attachment" "grafana" {
  role       = aws_iam_role.grafana.name
  policy_arn = aws_iam_policy.grafana.arn
}

# ── Mimir task role ───────────────────────────────────────────────────────────
# Mimir needs: read/write its S3 bucket, decrypt with KMS, read its secret

resource "aws_iam_role" "mimir" {
  name               = "${local.name_prefix}-mimir-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume_role.json
  tags               = var.tags
}

data "aws_iam_policy_document" "mimir" {
  statement {
    sid    = "MimirS3Access"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:ListBucket"
    ]
    resources = [
      var.mimir_bucket_arn,
      "${var.mimir_bucket_arn}/*"
    ]
  }

  statement {
    sid    = "MimirKMS"
    effect = "Allow"
    actions = [
      "kms:GenerateDataKey",
      "kms:Decrypt",
      "kms:DescribeKey"
    ]
    resources = [var.kms_key_arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${var.aws_region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_policy" "mimir" {
  name   = "${local.name_prefix}-mimir-policy"
  policy = data.aws_iam_policy_document.mimir.json
  tags   = var.tags
}

resource "aws_iam_role_policy_attachment" "mimir" {
  role       = aws_iam_role.mimir.name
  policy_arn = aws_iam_policy.mimir.arn
}

# ── Loki task role ────────────────────────────────────────────────────────────

resource "aws_iam_role" "loki" {
  name               = "${local.name_prefix}-loki-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume_role.json
  tags               = var.tags
}

data "aws_iam_policy_document" "loki" {
  statement {
    sid    = "LokiS3Access"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:ListBucket",
      "s3:GetBucketLocation"
    ]
    resources = [
      var.loki_bucket_arn,
      "${var.loki_bucket_arn}/*"
    ]
  }

  statement {
    sid    = "LokiKMS"
    effect = "Allow"
    actions = [
      "kms:GenerateDataKey",
      "kms:Decrypt",
      "kms:DescribeKey"
    ]
    resources = [var.kms_key_arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${var.aws_region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_policy" "loki" {
  name   = "${local.name_prefix}-loki-policy"
  policy = data.aws_iam_policy_document.loki.json
  tags   = var.tags
}

resource "aws_iam_role_policy_attachment" "loki" {
  role       = aws_iam_role.loki.name
  policy_arn = aws_iam_policy.loki.arn
}

# ── Tempo task role ───────────────────────────────────────────────────────────

resource "aws_iam_role" "tempo" {
  name               = "${local.name_prefix}-tempo-task-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume_role.json
  tags               = var.tags
}

data "aws_iam_policy_document" "tempo" {
  statement {
    sid    = "TempoS3Access"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:ListBucket"
    ]
    resources = [
      var.tempo_bucket_arn,
      "${var.tempo_bucket_arn}/*"
    ]
  }

  statement {
    sid    = "TempoKMS"
    effect = "Allow"
    actions = [
      "kms:GenerateDataKey",
      "kms:Decrypt",
      "kms:DescribeKey"
    ]
    resources = [var.kms_key_arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${var.aws_region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_policy" "tempo" {
  name   = "${local.name_prefix}-tempo-policy"
  policy = data.aws_iam_policy_document.tempo.json
  tags   = var.tags
}

resource "aws_iam_role_policy_attachment" "tempo" {
  role       = aws_iam_role.tempo.name
  policy_arn = aws_iam_policy.tempo.arn
}

# ── ECS task execution role (shared) ─────────────────────────────────────────
# Used by ECS agent to pull images and write logs. Separate from task roles.

resource "aws_iam_role" "ecs_execution" {
  name               = "${local.name_prefix}-ecs-execution-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_assume_role.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "ecs_execution_managed" {
  role       = aws_iam_role.ecs_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

# Allow ECS execution role to pull secrets for container env injection
data "aws_iam_policy_document" "ecs_execution_secrets" {
  statement {
    sid    = "PullSecrets"
    effect = "Allow"
    actions = [
      "secretsmanager:GetSecretValue"
    ]
    resources = [
      "arn:aws:secretsmanager:${var.aws_region}:${var.aws_account_id}:secret:${local.name_prefix}/*"
    ]
  }

  statement {
    sid    = "DecryptSecrets"
    effect = "Allow"
    actions = ["kms:Decrypt"]
    resources = [var.kms_key_arn]
  }
}

resource "aws_iam_policy" "ecs_execution_secrets" {
  name   = "${local.name_prefix}-ecs-execution-secrets-policy"
  policy = data.aws_iam_policy_document.ecs_execution_secrets.json
  tags   = var.tags
}

resource "aws_iam_role_policy_attachment" "ecs_execution_secrets" {
  role       = aws_iam_role.ecs_execution.name
  policy_arn = aws_iam_policy.ecs_execution_secrets.arn
}
