# terraform/modules/iam/main.tf
# Per-service ECS task roles following least privilege.
# - Grafana gets no AWS permissions at all: it only talks to Loki, Mimir, Tempo and its database.
# - Mimir, Loki and Tempo can each reach only their own bucket.
# - Credentials come from the ECS task metadata endpoint; there are no long-lived keys.

locals {
  name_prefix = "${var.project}-${var.environment}"

  storage_services = {
    mimir = var.mimir_bucket_arn
    loki  = var.loki_bucket_arn
    tempo = var.tempo_bucket_arn
  }
}

data "aws_iam_policy_document" "ecs_tasks_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.aws_account_id]
    }
  }
}

# ── Grafana task role (deliberately empty) ────────────────────────────────────

resource "aws_iam_role" "grafana" {
  name               = "${local.name_prefix}-grafana-task-role"
  description        = "Grafana tasks. No AWS permissions: Grafana never touches S3 or Secrets Manager directly."
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
  tags               = var.tags
}

# ── Storage task roles: Mimir, Loki, Tempo ────────────────────────────────────

resource "aws_iam_role" "storage" {
  for_each           = local.storage_services
  name               = "${local.name_prefix}-${each.key}-task-role"
  description        = "${each.key} tasks: read and write the ${each.key} bucket only"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
  tags               = var.tags
}

data "aws_iam_policy_document" "storage" {
  for_each = local.storage_services

  statement {
    sid       = "ListOwnBucket"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [each.value]
  }

  statement {
    sid       = "ReadWriteOwnObjects"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:GetObjectTagging", "s3:PutObjectTagging"]
    resources = ["${each.value}/*"]
  }

  statement {
    sid       = "UseKeyThroughS3Only"
    actions   = ["kms:GenerateDataKey", "kms:Decrypt", "kms:DescribeKey"]
    resources = [var.kms_key_arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["s3.${var.aws_region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "storage" {
  for_each = local.storage_services
  name     = "${each.key}-storage"
  role     = aws_iam_role.storage[each.key].id
  policy   = data.aws_iam_policy_document.storage[each.key].json
}

# ── ECS task execution role (shared) ──────────────────────────────────────────
# Used by the ECS agent, not the application: pull images, write logs, inject secrets.

resource "aws_iam_role" "ecs_execution" {
  name               = "${local.name_prefix}-ecs-execution-role"
  assume_role_policy = data.aws_iam_policy_document.ecs_tasks_assume.json
  tags               = var.tags
}

resource "aws_iam_role_policy_attachment" "ecs_execution_managed" {
  role       = aws_iam_role.ecs_execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

data "aws_iam_policy_document" "ecs_execution_secrets" {
  statement {
    sid     = "ReadStackSecrets"
    actions = ["secretsmanager:GetSecretValue"]
    resources = concat(
      ["arn:aws:secretsmanager:${var.aws_region}:${var.aws_account_id}:secret:${local.name_prefix}/*"],
      var.additional_secret_arns,
    )
  }

  statement {
    sid       = "DecryptSecrets"
    actions   = ["kms:Decrypt"]
    resources = [var.kms_key_arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${var.aws_region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "ecs_execution_secrets" {
  name   = "read-stack-secrets"
  role   = aws_iam_role.ecs_execution.id
  policy = data.aws_iam_policy_document.ecs_execution_secrets.json
}

# ── VPC Flow Logs role ────────────────────────────────────────────────────────

data "aws_iam_policy_document" "flow_logs_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [var.aws_account_id]
    }
  }
}

resource "aws_iam_role" "flow_logs" {
  name               = "${local.name_prefix}-vpc-flow-logs-role"
  assume_role_policy = data.aws_iam_policy_document.flow_logs_assume.json
  tags               = var.tags
}

data "aws_iam_policy_document" "flow_logs" {
  statement {
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
      "logs:DescribeLogGroups",
      "logs:DescribeLogStreams",
    ]
    resources = [var.flow_log_group_arn, "${var.flow_log_group_arn}:*"]
  }
}

resource "aws_iam_role_policy" "flow_logs" {
  name   = "write-flow-logs"
  role   = aws_iam_role.flow_logs.id
  policy = data.aws_iam_policy_document.flow_logs.json
}
