resource "aws_db_subnet_group" "this" {
  name        = var.name
  description = "Subnets of the Aurora cluster of the same name"
  subnet_ids  = var.subnet_ids
  tags        = var.tags

  # AWS does not move a cluster to another group in the same VPC. The cluster refuses the change of name.
  lifecycle {
    ignore_changes = [name]
  }
}

resource "aws_security_group" "this" {
  count = var.security_group == null ? 0 : 1

  # Not only the name, which the service that uses the database often has too: two groups of a VPC cannot share one.
  name = "${var.name}-rds"
  # Fixed, because a new description recreates the group, and AWS refuses a second one with the same name.
  description = "Aurora cluster ${var.name}"
  vpc_id      = var.security_group.vpc_id
  tags        = var.tags

  lifecycle {
    create_before_destroy = true
  }
}

# The rules have no tags: with one, AWS also asks for permission on the rule itself, besides the one on its group,
# and whoever may only change security groups could not create them.
resource "aws_vpc_security_group_ingress_rule" "client_group" {
  for_each = var.security_group == null ? {} : var.security_group.client_security_group_ids

  security_group_id            = aws_security_group.this[0].id
  description                  = "From ${each.key}"
  ip_protocol                  = "tcp"
  from_port                    = local.port
  to_port                      = local.port
  referenced_security_group_id = each.value

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_egress_rule" "client_group" {
  for_each = var.security_group == null ? {} : var.security_group.client_security_group_ids

  security_group_id            = each.value
  description                  = "To the Aurora cluster ${var.name}"
  ip_protocol                  = "tcp"
  from_port                    = local.port
  to_port                      = local.port
  referenced_security_group_id = aws_security_group.this[0].id

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "client_range" {
  for_each = var.security_group == null ? {} : var.security_group.client_cidr_ipv4

  security_group_id = aws_security_group.this[0].id
  description       = "From ${each.key}"
  ip_protocol       = "tcp"
  from_port         = local.port
  to_port           = local.port
  cidr_ipv4         = each.value

  lifecycle {
    create_before_destroy = true
  }
}
