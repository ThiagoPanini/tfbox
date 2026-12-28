locals {
  # The rules are of the link that the module creates: with one that exists, its owner writes them.
  load_balancer_rules = {
    for key, integration in var.integrations : key => integration.load_balancer
    if var.vpc_link != null && (integration.load_balancer == null ? false : integration.load_balancer.security_group != null)
  }
}

resource "aws_security_group" "vpc_link" {
  count = var.vpc_link == null ? 0 : 1

  name        = "${var.name}-vpc-link"
  description = "VPC link of the API Gateway of the same name"
  vpc_id      = var.vpc_link.vpc_id
  tags        = var.tags

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_apigatewayv2_vpc_link" "this" {
  count = var.vpc_link == null ? 0 : 1

  name               = var.name
  subnet_ids         = var.vpc_link.subnet_ids
  security_group_ids = [aws_security_group.vpc_link[0].id]
  tags               = var.tags

  # AWS changes no subnet of a link: the new one is there before the stage leaves the old one.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_egress_rule" "vpc_link" {
  for_each = local.load_balancer_rules

  security_group_id            = aws_security_group.vpc_link[0].id
  description                  = "To the load balancer of ${each.key}"
  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
  referenced_security_group_id = each.value.security_group.id
}

resource "aws_vpc_security_group_ingress_rule" "load_balancer" {
  for_each = local.load_balancer_rules

  security_group_id            = each.value.security_group.id
  description                  = "From the VPC link of ${var.name}"
  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
  referenced_security_group_id = aws_security_group.vpc_link[0].id
}
