# terraform/modules/ecs/main.tf
# ECS Fargate task definitions and services for all LGTM components.
# Each service gets its own task definition and task role.
# No public IP on any task — all traffic via ALB or internal VPC.

locals {
  name_prefix = "${var.project}-${var.environment}"
}

# ── ECS Cluster ───────────────────────────────────────────────────────────────

resource "aws_ecs_cluster" "main" {
  name = "${local.name_prefix}-cluster"

  setting {
    name  = "containerInsights"
    value = "enabled"    # CloudWatch Container Insights for ECS-level metrics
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

# ── CloudWatch Log Groups ─────────────────────────────────────────────────────

resource "aws_cloudwatch_log_group" "services" {
  for_each          = toset(["grafana", "mimir", "loki", "tempo", "agent", "alertmanager"])
  name              = "/ecs/${local.name_prefix}/${each.key}"
  retention_in_days = 30    # ECS logs — shorter retention; real logs go to Loki
  kms_key_id        = var.kms_key_arn
  tags              = var.tags
}

# ── Grafana ───────────────────────────────────────────────────────────────────

resource "aws_ecs_task_definition" "grafana" {
  family                   = "${local.name_prefix}-grafana"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.grafana_cpu
  memory                   = var.grafana_memory
  task_role_arn            = var.grafana_task_role_arn
  execution_role_arn       = var.ecs_execution_role_arn

  container_definitions = jsonencode([
    {
      name      = "grafana"
      image     = "grafana/grafana:${var.grafana_version}"
      essential = true
      user      = "472"    # Run as grafana user, not root

      portMappings = [
        { containerPort = 3000, protocol = "tcp" }
      ]

      readonlyRootFilesystem = true
      mountPoints = [
        { sourceVolume = "grafana-data", containerPath = "/var/lib/grafana", readOnly = false },
        { sourceVolume = "grafana-provisioning", containerPath = "/etc/grafana/provisioning", readOnly = true }
      ]

      environment = [
        { name = "GF_SECURITY_DISABLE_GRAVATAR",            value = "true" },
        { name = "GF_SECURITY_COOKIE_SECURE",               value = "true" },
        { name = "GF_SECURITY_STRICT_TRANSPORT_SECURITY",   value = "true" },
        { name = "GF_AUTH_ANONYMOUS_ENABLED",               value = "false" },
        { name = "GF_USERS_ALLOW_SIGN_UP",                  value = "false" },
        { name = "GF_ANALYTICS_REPORTING_ENABLED",          value = "false" },
        { name = "GF_SERVER_DOMAIN",                        value = var.grafana_domain },
        { name = "GF_SERVER_ROOT_URL",                      value = "https://${var.grafana_domain}" },
        # SSO (SAML) — IdP metadata URL is not secret
        { name = "GF_AUTH_SAML_ENABLED",                    value = tostring(var.saml_enabled) },
        { name = "GF_AUTH_SAML_IDP_METADATA_URL",          value = var.saml_idp_metadata_url },
        { name = "GF_AUTH_SAML_ROLE_VALUES_ADMIN",          value = var.saml_admin_group },
        { name = "GF_AUTH_SAML_ROLE_VALUES_EDITOR",        value = var.saml_editor_group },
      ]

      # Secrets injected from Secrets Manager — never in env vars above
      secrets = [
        {
          name      = "GF_DATABASE_PASSWORD"
          valueFrom = "${var.grafana_db_secret_arn}:password::"
        },
        {
          name      = "GF_SMTP_PASSWORD"
          valueFrom = "${var.grafana_smtp_secret_arn}:password::"
        },
        {
          name      = "GF_AUTH_SAML_PRIVATE_KEY_PATH"
          valueFrom = var.grafana_saml_key_secret_arn
        }
      ]

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.services["grafana"].name
          awslogs-region        = var.aws_region
          awslogs-stream-prefix = "ecs"
        }
      }

      healthCheck = {
        command     = ["CMD-SHELL", "wget -q --spider http://localhost:3000/api/health || exit 1"]
        interval    = 10
        timeout     = 5
        retries     = 5
        startPeriod = 30
      }
    }
  ])

  volume {
    name = "grafana-data"
    efs_volume_configuration {
      file_system_id = var.grafana_efs_id
      root_directory = "/grafana"
      transit_encryption = "ENABLED"
      authorization_config {
        access_point_id = var.grafana_efs_access_point_id
        iam             = "ENABLED"
      }
    }
  }

  volume {
    name = "grafana-provisioning"
    # Provisioning config from S3 or embedded in image — adjust as needed
  }

  tags = var.tags
}

resource "aws_ecs_service" "grafana" {
  name            = "${local.name_prefix}-grafana"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.grafana.arn
  desired_count   = var.grafana_desired_count

  capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = 1
    base              = 1
  }

  network_configuration {
    subnets          = var.private_subnet_ids
    security_groups  = [var.grafana_security_group_id]
    assign_public_ip = false    # Never assign public IP to data plane services
  }

  load_balancer {
    target_group_arn = var.grafana_target_group_arn
    container_name   = "grafana"
    container_port   = 3000
  }

  deployment_configuration {
    minimum_healthy_percent = 100   # Zero-downtime deployments
    maximum_percent         = 200
  }

  deployment_circuit_breaker {
    enable   = true
    rollback = true    # Auto-rollback on deployment failure
  }

  # Spread tasks across AZs for availability
  ordered_placement_strategy {
    type  = "spread"
    field = "attribute:ecs.availability-zone"
  }

  enable_execute_command = false    # Disable in prod; enable temporarily for debugging only

  tags = var.tags

  lifecycle {
    ignore_changes = [desired_count]    # Allow autoscaling to manage this
  }
}

# ── Autoscaling — Grafana ─────────────────────────────────────────────────────

resource "aws_appautoscaling_target" "grafana" {
  max_capacity       = 4
  min_capacity       = var.grafana_desired_count
  resource_id        = "service/${aws_ecs_cluster.main.name}/${aws_ecs_service.grafana.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  service_namespace  = "ecs"
}

resource "aws_appautoscaling_policy" "grafana_cpu" {
  name               = "${local.name_prefix}-grafana-cpu-scaling"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.grafana.resource_id
  scalable_dimension = aws_appautoscaling_target.grafana.scalable_dimension
  service_namespace  = aws_appautoscaling_target.grafana.service_namespace

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
    target_value       = 70.0
    scale_in_cooldown  = 300
    scale_out_cooldown = 60
  }
}

# ── Mimir, Loki, Tempo follow the same pattern ───────────────────────────────
# (abbreviated for brevity — see modules/ecs/loki.tf, mimir.tf, tempo.tf)
# Each gets: task_definition, service, autoscaling_target, autoscaling_policy
# Key differences: image, ports, config volume, task role, security group

resource "aws_ecs_task_definition" "loki" {
  family                   = "${local.name_prefix}-loki"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.loki_cpu
  memory                   = var.loki_memory
  task_role_arn            = var.loki_task_role_arn
  execution_role_arn       = var.ecs_execution_role_arn

  container_definitions = jsonencode([
    {
      name      = "loki"
      image     = "grafana/loki:${var.loki_version}"
      essential = true
      user      = "10001"

      command = ["-config.file=/etc/loki/loki-config.yml"]

      portMappings = [
        { containerPort = 3100, protocol = "tcp" }
      ]

      readonlyRootFilesystem = true

      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.services["loki"].name
          awslogs-region        = var.aws_region
          awslogs-stream-prefix = "ecs"
        }
      }

      healthCheck = {
        command     = ["CMD-SHELL", "wget -q --spider http://localhost:3100/ready || exit 1"]
        interval    = 10
        timeout     = 5
        retries     = 10
        startPeriod = 45
      }
    }
  ])

  tags = var.tags
}

resource "aws_ecs_service" "loki" {
  name            = "${local.name_prefix}-loki"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.loki.arn
  desired_count   = 1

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

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  tags = var.tags
}
