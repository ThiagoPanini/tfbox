locals {
  # The object of the group decides, and not its ID: the ID of a group created in the same apply is only
  # known after it, and a for_each that compares it with null fails in the plan.
  # The key is the port, so a change of port is two rules more and two less: with create_before_destroy,
  # the new port opens before the service changes, and the previous one closes after it. That is only
  # after the deployment if the apply waits for it, which wait_for_steady_state can turn off.
  load_balancer_groups = var.load_balancer == null ? {} : var.load_balancer.security_group == null ? {} : {
    (var.port) = var.load_balancer.security_group.id
  }

  # The same for what calls the service without a load balancer, such as the VPC link of an API.
  service_discovery_groups = var.service_discovery == null ? {} : var.service_discovery.security_group == null ? {} : {
    (var.port) = var.service_discovery.security_group.id
  }
}

resource "aws_security_group" "this" {
  count = var.security_group == null ? 0 : 1

  name = var.name
  # Fixed, because a new description recreates the group, and AWS refuses a second one with the same name.
  description = "Tasks of the ECS service of the same name"
  vpc_id      = var.security_group.vpc_id

  tags = var.tags

  # AWS only deletes a group that no task uses, so the service must leave it first.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_egress_rule" "this" {
  for_each = var.security_group == null ? {} : var.security_group.egress_rules

  security_group_id = aws_security_group.this[0].id
  description       = each.value.description

  ip_protocol = each.value.ip_protocol
  from_port   = each.value.from_port
  to_port     = each.value.to_port

  cidr_ipv4                    = each.value.cidr_ipv4
  cidr_ipv6                    = each.value.cidr_ipv6
  prefix_list_id               = each.value.prefix_list_id
  referenced_security_group_id = each.value.referenced_security_group_id

  # A group being replaced keeps its rules until the service leaves it.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "this" {
  for_each = var.security_group == null ? {} : var.security_group.ingress_rules

  security_group_id = aws_security_group.this[0].id
  description       = each.value.description

  ip_protocol = each.value.ip_protocol
  from_port   = each.value.from_port
  to_port     = each.value.to_port

  cidr_ipv4                    = each.value.cidr_ipv4
  cidr_ipv6                    = each.value.cidr_ipv6
  prefix_list_id               = each.value.prefix_list_id
  referenced_security_group_id = each.value.referenced_security_group_id

  # A group being replaced keeps its rules until the service leaves it.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "load_balancer" {
  for_each = local.load_balancer_groups

  security_group_id = aws_security_group.this[0].id
  description       = "From the load balancer"

  ip_protocol                  = "tcp"
  from_port                    = var.port
  to_port                      = var.port
  referenced_security_group_id = each.value

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_egress_rule" "load_balancer" {
  for_each = local.load_balancer_groups

  security_group_id = each.value
  description       = "To the ECS service ${var.name}"

  ip_protocol                  = "tcp"
  from_port                    = var.port
  to_port                      = var.port
  referenced_security_group_id = aws_security_group.this[0].id

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "service_discovery" {
  for_each = local.service_discovery_groups

  security_group_id = aws_security_group.this[0].id
  description       = "From the callers of the service"

  ip_protocol                  = "tcp"
  from_port                    = var.port
  to_port                      = var.port
  referenced_security_group_id = each.value

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_egress_rule" "service_discovery" {
  for_each = local.service_discovery_groups

  security_group_id = each.value
  description       = "To the ECS service ${var.name}"

  ip_protocol                  = "tcp"
  from_port                    = var.port
  to_port                      = var.port
  referenced_security_group_id = aws_security_group.this[0].id

  lifecycle {
    create_before_destroy = true
  }
}
