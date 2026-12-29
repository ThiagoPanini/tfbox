locals {
  # A zone without a NAT gateway uses the one of the first zone that has it, in alphabetical order, so the
  # order of availability_zones never changes the address that a zone goes out with.
  nat_zone_of = length(var.nat_gateways) == 0 ? {} : {
    for zone in var.availability_zones : zone => contains(keys(var.nat_gateways), zone) ? zone : sort(keys(var.nat_gateways))[0]
  }
}

resource "aws_eip" "nat" {
  # The object decides, and not the ID, which may only be known after the apply.
  for_each = { for zone, nat in var.nat_gateways : zone => nat if nat.elastic_ip == null }

  domain = "vpc"

  tags = merge(var.tags, { Name = "${var.name}-nat-${each.key}" })

  # AWS only releases the address after the internet gateway, and Terraform does not see it.
  depends_on = [aws_internet_gateway.this]
}

# Without create_before_destroy, which would go up to the subnets and the VPC, and then a NAT gateway
# created again with the same address would fail.
resource "aws_nat_gateway" "this" {
  for_each = var.nat_gateways

  allocation_id = each.value.elastic_ip == null ? aws_eip.nat[each.key].allocation_id : each.value.elastic_ip.allocation_id
  subnet_id     = aws_subnet.public[each.key].id

  tags = merge(var.tags, { Name = "${var.name}-nat-${each.key}" })

  # The NAT gateway goes out through the route of its subnet, and Terraform does not see it either.
  depends_on = [aws_route.public_internet, aws_route_table_association.public]
}

resource "aws_route" "private_nat" {
  for_each = local.nat_zone_of

  route_table_id         = aws_route_table.private[each.key].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this[each.value].id
}
