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
