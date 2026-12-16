# terraform/modules/ecs/grafana.tf
# Grafana behind the ALB. State lives in PostgreSQL (RDS), so tasks are stateless and scale out.

locals {
  grafana_datasources = templatefile("${path.module}/templates/grafana-datasources.yaml.tftpl", {
    mimir_url = local.mimir_url
    loki_url  = local.loki_url
    tempo_url = local.tempo_url
  })

  grafana_environment = concat(
    [
      { name = "GF_SERVER_DOMAIN", value = var.grafana_domain },
      { name = "GF_SERVER_ROOT_URL", value = "https://${var.grafana_domain}" },
      { name = "GF_SERVER_ROUTER_LOGGING", value = "true" }, # one log line per request, with status: feeds the security dashboard
      { name = "GF_SECURITY_ADMIN_USER", value = "admin" },
      { name = "GF_SECURITY_COOKIE_SECURE", value = "true" },
      { name = "GF_SECURITY_COOKIE_SAMESITE", value = "strict" },
      { name = "GF_SECURITY_STRICT_TRANSPORT_SECURITY", value = "true" },
      { name = "GF_SECURITY_CONTENT_SECURITY_POLICY", value = "true" },
      { name = "GF_SECURITY_DISABLE_GRAVATAR", value = "true" },
      { name = "GF_AUTH_ANONYMOUS_ENABLED", value = "false" },
      { name = "GF_USERS_ALLOW_SIGN_UP", value = "false" },
      { name = "GF_ANALYTICS_REPORTING_ENABLED", value = "false" },
      { name = "GF_ANALYTICS_CHECK_FOR_UPDATES", value = "false" },
      { name = "GF_LOG_MODE", value = "console" },
      { name = "GF_DATABASE_TYPE", value = "postgres" },
      { name = "GF_DATABASE_HOST", value = "${var.database_address}:${var.database_port}" },
      { name = "GF_DATABASE_NAME", value = var.database_name },
      { name = "GF_DATABASE_SSL_MODE", value = "require" },
    ],
    var.oidc.enabled ? [
      { name = "GF_AUTH_GENERIC_OAUTH_ENABLED", value = "true" },
      { name = "GF_AUTH_GENERIC_OAUTH_NAME", value = var.oidc.name },
      { name = "GF_AUTH_GENERIC_OAUTH_CLIENT_ID", value = var.oidc.client_id },
      { name = "GF_AUTH_GENERIC_OAUTH_SCOPES", value = var.oidc.scopes },
      { name = "GF_AUTH_GENERIC_OAUTH_AUTH_URL", value = var.oidc.auth_url },
      { name = "GF_AUTH_GENERIC_OAUTH_TOKEN_URL", value = var.oidc.token_url },
      { name = "GF_AUTH_GENERIC_OAUTH_API_URL", value = var.oidc.api_url },
      { name = "GF_AUTH_GENERIC_OAUTH_USE_PKCE", value = "true" },
      { name = "GF_AUTH_GENERIC_OAUTH_ALLOW_SIGN_UP", value = "true" }, # SSO users are created on first login
      { name = "GF_AUTH_GENERIC_OAUTH_ROLE_ATTRIBUTE_PATH", value = var.oidc.role_attribute_path },
      { name = "GF_AUTH_GENERIC_OAUTH_ROLE_ATTRIBUTE_STRICT", value = "true" }, # no mapped role, no access
    ] : [],
    var.smtp.enabled ? [
      { name = "GF_SMTP_ENABLED", value = "true" },
      { name = "GF_SMTP_HOST", value = var.smtp.host },
      { name = "GF_SMTP_USER", value = var.smtp.user },
      { name = "GF_SMTP_FROM_ADDRESS", value = var.smtp.from_address },
    ] : [],
  )

  # Injected by the ECS agent from Secrets Manager: never stored in the task definition
  grafana_secrets = concat(
    [
      { name = "GF_SECURITY_ADMIN_PASSWORD", valueFrom = "${var.grafana_admin_secret_arn}:password::" },
      { name = "GF_DATABASE_USER", valueFrom = "${var.database_secret_arn}:username::" },
      { name = "GF_DATABASE_PASSWORD", valueFrom = "${var.database_secret_arn}:password::" },
    ],
    var.oidc.enabled ? [
      { name = "GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET", valueFrom = var.oidc.client_secret_arn },
    ] : [],
    var.smtp.enabled ? [
      { name = "GF_SMTP_PASSWORD", valueFrom = var.smtp.password_secret_arn },
    ] : [],
  )
}

resource "aws_ecs_task_definition" "grafana" {
  family                   = "${local.name_prefix}-grafana"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"
  cpu                      = var.grafana_cpu
  memory                   = var.grafana_memory
  task_role_arn            = var.grafana_task_role_arn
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
        "echo \"$DATASOURCES_B64\" | base64 -d > /provisioning/datasources.yaml && chown -R 472:0 /grafana-data && chmod 1777 /grafana-tmp",
      ]
      environment = [{ name = "DATASOURCES_B64", value = base64encode(local.grafana_datasources) }]
      mountPoints = [
        { sourceVolume = "provisioning", containerPath = "/provisioning", readOnly = false },
        { sourceVolume = "data", containerPath = "/grafana-data", readOnly = false },
        { sourceVolume = "tmp", containerPath = "/grafana-tmp", readOnly = false },
      ]
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = aws_cloudwatch_log_group.services["grafana"].name
          awslogs-region        = var.aws_region
          awslogs-stream-prefix = "init"
        }
      }
    },
    {
      name                   = "grafana"
      image                  = "grafana/grafana:${var.grafana_version}"
      essential              = true
      user                   = "472" # the image's grafana user, not root
      readonlyRootFilesystem = true
      dependsOn              = [{ containerName = "init", condition = "SUCCESS" }]
      portMappings           = [{ containerPort = 3000, protocol = "tcp" }]
      environment            = local.grafana_environment
      secrets                = local.grafana_secrets
      mountPoints = [
        { sourceVolume = "provisioning", containerPath = "/etc/grafana/provisioning/datasources", readOnly = true },
        { sourceVolume = "data", containerPath = "/var/lib/grafana", readOnly = false },
        { sourceVolume = "tmp", containerPath = "/tmp", readOnly = false },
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
        interval    = 15
        timeout     = 5
        retries     = 5
        startPeriod = 60
      }
    },
  ])

  volume {
    name = "provisioning"
  }

  volume {
    name = "data"
  }

  volume {
    name = "tmp"
  }

  tags = var.tags
}

resource "aws_ecs_service" "grafana" {
  name                              = "${local.name_prefix}-grafana"
  cluster                           = aws_ecs_cluster.main.id
  task_definition                   = aws_ecs_task_definition.grafana.arn
  desired_count                     = var.grafana_desired_count
  health_check_grace_period_seconds = 90
  propagate_tags                    = "SERVICE"

  capacity_provider_strategy {
    capacity_provider = "FARGATE"
    weight            = 1
    base              = 1
  }

  # Fargate spreads tasks across the subnets' AZs on its own
  network_configuration {
    subnets          = var.private_subnet_ids
    security_groups  = [var.grafana_security_group_id]
    assign_public_ip = false
  }

  load_balancer {
    target_group_arn = var.grafana_target_group_arn
    container_name   = "grafana"
    container_port   = 3000
  }

  # Zero-downtime rolling deploys
  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200

  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  enable_execute_command = false

  tags = var.tags

  lifecycle {
    ignore_changes = [desired_count] # autoscaling owns this after creation
  }

  depends_on = [aws_ecs_cluster_capacity_providers.main]
}

resource "aws_appautoscaling_target" "grafana" {
  max_capacity       = var.grafana_max_count
  min_capacity       = var.grafana_desired_count
  resource_id        = "service/${aws_ecs_cluster.main.name}/${aws_ecs_service.grafana.name}"
  scalable_dimension = "ecs:service:DesiredCount"
  service_namespace  = "ecs"
}

resource "aws_appautoscaling_policy" "grafana_cpu" {
  name               = "${local.name_prefix}-grafana-cpu"
  policy_type        = "TargetTrackingScaling"
  resource_id        = aws_appautoscaling_target.grafana.resource_id
  scalable_dimension = aws_appautoscaling_target.grafana.scalable_dimension
  service_namespace  = aws_appautoscaling_target.grafana.service_namespace

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
    target_value       = 70
    scale_in_cooldown  = 300
    scale_out_cooldown = 60
  }
}
