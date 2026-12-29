locals {
  region = replace(var.availability_zones[0], "/[a-z]$/", "")

  # Never the table of the isolated subnets.
  gateway_endpoint_tables = merge([
    for service in keys(var.gateway_endpoints) : merge(
      { "${service}/public" = { service = service, zone = null } },
      { for zone in var.availability_zones : "${service}/private-${zone}" => { service = service, zone = zone } }
    )
  ]...)
}

# Without a policy of its own, because removing one from the code does not undo it in AWS.
resource "aws_vpc_endpoint" "gateway" {
  for_each = var.gateway_endpoints

  vpc_id            = aws_vpc.this.id
  vpc_endpoint_type = "Gateway"
  service_name      = "com.amazonaws.${local.region}.${each.key}"

  tags = merge(var.tags, { Name = "${var.name}-${each.key}" })
}

# Apart from the endpoint, so the association that someone writes to a table of theirs survives.
resource "aws_vpc_endpoint_route_table_association" "gateway" {
  for_each = local.gateway_endpoint_tables

  vpc_endpoint_id = aws_vpc_endpoint.gateway[each.value.service].id
  route_table_id  = each.value.zone == null ? aws_route_table.public.id : aws_route_table.private[each.value.zone].id
}

resource "aws_security_group" "endpoints" {
  count = length(var.interface_endpoints) == 0 ? 0 : 1

  name = "${var.name}-endpoints"
  # Fixed, because a new description recreates the group.
  description = "Interface endpoints of the VPC"
  vpc_id      = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name}-endpoints" })

  # AWS only deletes a group that no endpoint uses. Without this, a change of name would delete the group
  # before taking it from the endpoints.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_ingress_rule" "endpoints" {
  count = length(var.interface_endpoints) == 0 ? 0 : 1

  security_group_id = aws_security_group.endpoints[0].id
  description       = "HTTPS from the VPC"

  ip_protocol = "tcp"
  from_port   = 443
  to_port     = 443
  cidr_ipv4   = var.cidr_block

  tags = merge(var.tags, { Name = "${var.name}-endpoints" })

  # A group being replaced keeps its rule until the endpoints leave it.
  lifecycle {
    create_before_destroy = true
  }
}

# Every argument is written, because taking one out of the code does not undo it in AWS.
resource "aws_vpc_endpoint" "interface" {
  for_each = var.interface_endpoints

  vpc_id              = aws_vpc.this.id
  vpc_endpoint_type   = "Interface"
  service_name        = coalesce(each.value.service_name, "com.amazonaws.${local.region}.${each.key}")
  private_dns_enabled = true
  subnet_ids          = [for zone in coalesce(each.value.availability_zones, var.availability_zones) : aws_subnet.private[zone].id]
  security_group_ids  = aws_security_group.endpoints[*].id

  tags = merge(var.tags, { Name = "${var.name}-${each.key}" })
}
