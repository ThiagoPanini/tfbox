locals {
  # The load balancers whose rules the module writes, by integration. Only with a link of its own: in
  # one that exists, a second API would write the same rules, which AWS refuses. Level by level: try()
  # over an unknown attribute would make the whole filter unknown.
  load_balancer_rules = {
    for key, integration in var.integrations : key => integration.load_balancer
    if var.vpc_link != null && (integration.load_balancer == null ? false : integration.load_balancer.security_group != null)
  }
}

# Neither the group nor the link reads integrations: what is behind them receives the ID of the group,
# and gives back the ARN that integrations take.
resource "aws_security_group" "vpc_link" {
  count = var.vpc_link == null ? 0 : 1

  name = "${var.name}-vpc-link"
  # Fixed, because a new description recreates the group, and AWS refuses a second one with the same name.
  description = "VPC link of the API Gateway of the same name"
  vpc_id      = var.vpc_link.vpc_id

  tags = var.tags

  # AWS only deletes a group that no link uses, so the new one comes before the old one goes.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_apigatewayv2_vpc_link" "this" {
  count = var.vpc_link == null ? 0 : 1

  name               = var.name
  subnet_ids         = var.vpc_link.subnet_ids
  security_group_ids = [aws_security_group.vpc_link[0].id]

  tags = var.tags

  # AWS changes neither the subnets nor the groups of a link, and only deletes one that no integration
  # uses. So a new one comes first, and the integrations move to it before the old one goes.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_egress_rule" "vpc_link" {
  for_each = local.load_balancer_rules

  security_group_id = aws_security_group.vpc_link[0].id
  description       = "To the load balancer of ${each.key}"

  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
  referenced_security_group_id = each.value.security_group.id
}

resource "aws_vpc_security_group_ingress_rule" "load_balancer" {
  for_each = local.load_balancer_rules

  security_group_id = each.value.security_group.id
  description       = "From the VPC link of ${var.name}"

  ip_protocol                  = "tcp"
  from_port                    = each.value.port
  to_port                      = each.value.port
  referenced_security_group_id = aws_security_group.vpc_link[0].id
}
