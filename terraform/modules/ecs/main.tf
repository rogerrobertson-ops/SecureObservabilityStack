# terraform/modules/ecs/main.tf
# ECS Fargate cluster running Grafana, Loki, Mimir and Tempo.
#
# - No task has a public IP; Grafana is reached only through the ALB.
# - Loki, Mimir and Tempo register in a private Cloud Map namespace, so Grafana and
#   collectors in the VPC find them at <service>.<namespace>.
# - Containers run as non-root with read-only root filesystems. A short-lived "init"
#   container writes each service's rendered config to a shared volume and gives the
#   service user ownership of its data volume (Fargate bind mounts start out root-owned).

locals {
  name_prefix = "${var.project}-${var.environment}"
  namespace   = "${local.name_prefix}.internal"

  mimir_url = "http://mimir.${local.namespace}:9009"
  loki_url  = "http://loki.${local.namespace}:3100"
  tempo_url = "http://tempo.${local.namespace}:3200"

  init_image = "public.ecr.aws/docker/library/busybox:1.36.1"

  # Loki, Mimir and Tempo share one task shape; only these details differ.
  backends = {
    loki = {
      image         = "grafana/loki:${var.loki_version}"
      config_dir    = "/etc/loki"
      data_dir      = "/loki"
      ports         = [3100]
      cpu           = var.loki_cpu
      memory        = var.loki_memory
      task_role_arn = var.loki_task_role_arn
      config = templatefile("${path.module}/templates/loki.yaml.tftpl", {
        region          = var.aws_region
        bucket          = var.loki_bucket
        retention_hours = var.loki_retention_days * 24
      })
    }
    mimir = {
      image         = "grafana/mimir:${var.mimir_version}"
      config_dir    = "/etc/mimir"
      data_dir      = "/data"
      ports         = [9009]
      cpu           = var.mimir_cpu
      memory        = var.mimir_memory
      task_role_arn = var.mimir_task_role_arn
      config = templatefile("${path.module}/templates/mimir.yaml.tftpl", {
        region          = var.aws_region
        bucket          = var.mimir_bucket
        retention_hours = var.mimir_retention_days * 24
      })
    }
    tempo = {
      image         = "grafana/tempo:${var.tempo_version}"
      config_dir    = "/etc/tempo"
      data_dir      = "/var/tempo"
      ports         = [3200, 4317, 4318]
      cpu           = var.tempo_cpu
      memory        = var.tempo_memory
      task_role_arn = var.tempo_task_role_arn
      config = templatefile("${path.module}/templates/tempo.yaml.tftpl", {
        region          = var.aws_region
        bucket          = var.tempo_bucket
        retention_hours = var.tempo_retention_days * 24
        mimir_url       = local.mimir_url
      })
    }
  }
}

# ── Cluster ───────────────────────────────────────────────────────────────────

resource "aws_ecs_cluster" "main" {
  name = "${local.name_prefix}-cluster"

  setting {
    name  = "containerInsights"
    value = "enabled"
  }

  tags = var.tags
}

resource "aws_ecs_cluster_capacity_providers" "main" {
  cluster_name       = aws_ecs_cluster.main.name
  capacity_providers = ["FARGATE", "FARGATE_SPOT"]

  default_capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = 1
    base              = 1
  }
}

# ── Service discovery ─────────────────────────────────────────────────────────

resource "aws_service_discovery_private_dns_namespace" "main" {
  name        = local.namespace
  description = "Internal DNS for the ${local.name_prefix} observability backends"
  vpc         = var.vpc_id
  tags        = var.tags
}

resource "aws_service_discovery_service" "backend" {
  for_each = local.backends
  name     = each.key

  dns_config {
    namespace_id   = aws_service_discovery_private_dns_namespace.main.id
    routing_policy = "MULTIVALUE"

    dns_records {
      type = "A"
      ttl  = 10
    }
  }

  tags = var.tags
}

# ── Logs (KMS-encrypted) ──────────────────────────────────────────────────────

resource "aws_cloudwatch_log_group" "services" {
  for_each          = toset(["grafana", "loki", "mimir", "tempo"])
  name              = "/ecs/${local.name_prefix}/${each.key}"
  retention_in_days = var.container_log_retention_days
  kms_key_id        = var.kms_key_arn
  tags              = var.tags
}

# ── Loki, Mimir, Tempo ────────────────────────────────────────────────────────

resource "aws_ecs_task_definition" "backend" {
  for_each = local.backends

  family                   = "${local.name_prefix}-${each.key}"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = each.value.cpu
  memory                   = each.value.memory
  task_role_arn            = each.value.task_role_arn
  execution_role_arn       = var.ecs_execution_role_arn

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  container_definitions = jsonencode([
    {
      name                   = "init"
      image                  = local.init_image
      essential              = false
      readonlyRootFilesystem = true
      command = [
        "sh", "-c",
        "echo \"$CONFIG_B64\" | base64 -d > /config/config.yaml && chown -R 10001:10001 /data",
      ]
      environment = [{ name = "CONFIG_B64", value = base64encode(each.value.config) }]
      mountPoints = [
        { sourceVolume = "config", containerPath = "/config", readOnly = false },
        { sourceVolume = "data", containerPath = "/data", readOnly = false },
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.services[each.key].name
          awslogs-region        = var.aws_region
          awslogs-stream-prefix = "init"
        }
      }
    },
    {
      name                   = each.key
      image                  = each.value.image
      essential              = true
      user                   = "10001"
      readonlyRootFilesystem = true
      command                = ["-config.file=${each.value.config_dir}/config.yaml"]
      dependsOn              = [{ containerName = "init", condition = "SUCCESS" }]
      portMappings           = [for port in each.value.ports : { containerPort = port, protocol = "tcp" }]
      mountPoints = [
        { sourceVolume = "config", containerPath = each.value.config_dir, readOnly = true },
        { sourceVolume = "data", containerPath = each.value.data_dir, readOnly = false },
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.services[each.key].name
          awslogs-region        = var.aws_region
          awslogs-stream-prefix = "ecs"
        }
      }
    },
  ])

  volume {
    name = "config"
  }

  volume {
    name = "data"
  }

  tags = var.tags
}

resource "aws_ecs_service" "backend" {
  for_each = local.backends

  name            = "${local.name_prefix}-${each.key}"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.backend[each.key].arn
  desired_count   = 1 # monolithic mode: one instance; see docs/runbooks/scaling.md
  propagate_tags  = "SERVICE"

  capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = 1
    base              = 1
  }

  network_configuration {
    subnets          = var.private_subnet_ids
    security_groups  = [var.data_plane_security_group_id]
    assign_public_ip = false
  }

  service_registries {
    registry_arn = aws_service_discovery_service.backend[each.key].arn
  }

  # Single instance with local WAL: stop the old task before starting the new one
  deployment_minimum_healthy_percent = 0
  deployment_maximum_percent         = 100

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  enable_execute_command = false

  tags = var.tags

  depends_on = [aws_ecs_cluster_capacity_providers.main]
}
