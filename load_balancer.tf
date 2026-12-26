locals {
  rule     = var.load_balancer == null ? null : var.load_balancer.rule
  listener = var.load_balancer == null ? null : var.load_balancer.listener

  # The defaults of the variable only fill in an object that is given. These are the same ones.
  target_health_check = var.load_balancer == null ? null : var.load_balancer.health_check == null ? {
    path                = null
    matcher             = null
    interval            = 10
    timeout             = 5
    healthy_threshold   = 2
    unhealthy_threshold = 3
  } : var.load_balancer.health_check

  # What each form of load_balancer that creates a target group puts in it.
  rule_target_group = local.rule == null ? null : {
    protocol             = coalesce(var.load_balancer.protocol, "HTTP")
    protocol_version     = coalesce(var.load_balancer.protocol_version, "HTTP1")
    preserve_client_ip   = null
    deregistration_delay = coalesce(var.load_balancer.deregistration_delay, 30)

    # Over gRPC, the defaults of AWS. They are sent because AWS keeps the last value of what is left out.
    health_check = {
      protocol = coalesce(var.load_balancer.protocol, "HTTP")
      path     = coalesce(local.target_health_check.path, var.load_balancer.protocol_version == "GRPC" ? "/AWS.ALB/healthcheck" : "/")
      matcher  = coalesce(local.target_health_check.matcher, var.load_balancer.protocol_version == "GRPC" ? "12" : "200")
    }
  }

  listener_target_group = local.listener == null ? null : {
    protocol             = "TCP"
    protocol_version     = null
    preserve_client_ip   = local.listener.preserve_client_ip
    deregistration_delay = coalesce(var.load_balancer.deregistration_delay, 120)

    # Without a path, the check is over TCP. The empty strings clear what an earlier HTTP check had: the
    # provider keeps the last value of a null, and refuses it in a TCP check.
    health_check = local.target_health_check.path == null ? { protocol = "TCP", path = "", matcher = "" } : {
      protocol = "HTTP"
      path     = local.target_health_check.path
      matcher  = coalesce(local.target_health_check.matcher, "200")
    }
  }

  target_group = local.rule == null ? local.listener_target_group : local.rule_target_group

  target_group_vpc_id = local.target_group == null ? null : coalesce(var.load_balancer.vpc_id, one(var.security_group[*].vpc_id))

  # A target group never changes these, and AWS refuses a second one with the same name. With them in
  # the name, a change creates another target group before the current one is destroyed. Another way of
  # computing it would replace the one of every service.
  target_group_name = local.target_group == null ? null : join("-", [
    var.name,
    substr(sha256(jsonencode([local.target_group.protocol, local.target_group.protocol_version, local.target_group_vpc_id])), 0, 4),
  ])

  target_group_arn = (
    var.load_balancer == null ? null :
    local.target_group == null ? var.load_balancer.target_group_arn : aws_lb_target_group.this[0].arn
  )
}

resource "aws_lb_target_group" "this" {
  count = local.target_group == null ? 0 : 1

  name        = local.target_group_name
  target_type = "ip"
  vpc_id      = local.target_group_vpc_id

  # Only a default: ECS registers each task with the port of the container.
  port = var.port

  protocol         = local.target_group.protocol
  protocol_version = local.target_group.protocol_version

  deregistration_delay = local.target_group.deregistration_delay
  preserve_client_ip   = local.target_group.preserve_client_ip

  # The provider takes a health check without a protocol for an HTTP one, whatever the target group speaks.
  health_check {
    protocol            = local.target_group.health_check.protocol
    path                = local.target_group.health_check.path
    matcher             = local.target_group.health_check.matcher
    interval            = local.target_health_check.interval
    timeout             = local.target_health_check.timeout
    healthy_threshold   = local.target_health_check.healthy_threshold
    unhealthy_threshold = local.target_health_check.unhealthy_threshold
  }

  tags = var.tags

  # A listener rule only lets go of a target group once it has another one to point to.
  lifecycle {
    create_before_destroy = true

    # AWS never changes it, so a new port of the container would replace the target group for nothing.
    ignore_changes = [port]
  }
}

resource "aws_lb_listener_rule" "this" {
  count = local.rule == null ? 0 : 1

  listener_arn = local.rule.listener_arn

  # Without one, the provider puts the rule after all the others of the listener.
  priority = local.rule.priority

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this[0].arn
  }

  dynamic "condition" {
    for_each = length(local.rule.hosts) == 0 ? [] : [local.rule.hosts]

    content {
      host_header {
        values = condition.value
      }
    }
  }

  dynamic "condition" {
    for_each = length(local.rule.paths) == 0 ? [] : [local.rule.paths]

    content {
      path_pattern {
        values = condition.value
      }
    }
  }

  tags = var.tags
}

# The object decides, because the ARN of a certificate created in the same apply is unknown in the plan.
resource "aws_lb_listener_certificate" "this" {
  count = local.rule == null ? 0 : local.rule.certificate == null ? 0 : 1

  listener_arn    = local.rule.listener_arn
  certificate_arn = local.rule.certificate.arn

  # The domain always has one of the two certificates while one takes the place of the other.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_lb_listener" "this" {
  count = local.listener == null ? 0 : 1

  load_balancer_arn = local.listener.load_balancer_arn
  port              = local.listener.port
  protocol          = local.listener.protocol
  certificate_arn   = local.listener.certificate_arn

  # AWS refuses a policy in a TCP listener.
  ssl_policy = local.listener.protocol == "TLS" ? local.listener.ssl_policy : null

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.this[0].arn
  }

  tags = var.tags
}
