# terraform/modules/stack/alb.tf
# Internet-facing Application Load Balancer: the only public entry point.
# TLS 1.2+ with ACM certificate, HTTP redirected to HTTPS, access logs to S3.

resource "aws_lb" "grafana" {
  name               = "${local.name_prefix}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [module.networking.alb_security_group_id]
  subnets            = module.networking.public_subnet_ids

  drop_invalid_header_fields = true
  enable_deletion_protection = var.deletion_protection

  access_logs {
    bucket  = module.monitoring.alb_logs_bucket_id
    prefix  = "alb"
    enabled = true
  }

  tags = var.tags

  # ELB checks it can write to the bucket when access logs are switched on
  depends_on = [module.monitoring]
}

resource "aws_lb_target_group" "grafana" {
  name                 = "${local.name_prefix}-grafana"
  port                 = 3000
  protocol             = "HTTP"
  vpc_id               = module.networking.vpc_id
  target_type          = "ip" # required for Fargate
  deregistration_delay = 30

  health_check {
    path                = "/api/health"
    matcher             = "200"
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 15
  }

  tags = var.tags
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.grafana.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06" # TLS 1.2 and 1.3 only
  certificate_arn   = var.acm_certificate_arn

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.grafana.arn
  }

  tags = var.tags
}

resource "aws_lb_listener" "http_redirect" {
  load_balancer_arn = aws_lb.grafana.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "redirect"
    redirect {
      port        = "443"
      protocol    = "HTTPS"
      status_code = "HTTP_301"
    }
  }

  tags = var.tags
}
