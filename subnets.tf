locals {
  # The place of a subnet comes from its layer and from the letter of its zone, never from a position in
  # a list, so no change of zones moves the subnets that stay. The fourth layer is free.
  layers       = { public = 0, private = 1, isolated = 2 }
  zone_letters = ["a", "b", "c", "d", "e", "f", "g", "h"]
  subnet_ranges = {
    for layer, slot in local.layers : layer => {
      for zone in var.availability_zones : zone => try(
        var.subnet_cidr_blocks[layer][zone],
        cidrsubnet(var.cidr_block, 5, slot * 8 + index(local.zone_letters, substr(zone, -1, 1))),
        null
      )
    }
  }
}

resource "aws_subnet" "public" {
  for_each = local.subnet_ranges.public

  vpc_id                  = aws_vpc.this.id
  availability_zone       = each.key
  cidr_block              = each.value
  map_public_ip_on_launch = false

  tags = merge(var.tags, { Name = "${var.name}-public-${each.key}" })
}

resource "aws_subnet" "private" {
  for_each = local.subnet_ranges.private

  vpc_id                  = aws_vpc.this.id
  availability_zone       = each.key
  cidr_block              = each.value
  map_public_ip_on_launch = false

  tags = merge(var.tags, { Name = "${var.name}-private-${each.key}" })
}

resource "aws_subnet" "isolated" {
  for_each = local.subnet_ranges.isolated

  vpc_id                  = aws_vpc.this.id
  availability_zone       = each.key
  cidr_block              = each.value
  map_public_ip_on_launch = false

  tags = merge(var.tags, { Name = "${var.name}-isolated-${each.key}" })
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name}-public" })
}

# Routes and associations are resources apart, so the ones that someone writes outside of the module
# survive.
resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  route_table_id = aws_route_table.public.id
  subnet_id      = each.value.id
}

# One for each zone even with a single NAT gateway: with one table for all, the subnets would lose their
# routes in the apply that gives a zone its own NAT gateway.
resource "aws_route_table" "private" {
  for_each = aws_subnet.private

  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name}-private-${each.key}" })
}

resource "aws_route_table_association" "private" {
  for_each = aws_subnet.private

  route_table_id = aws_route_table.private[each.key].id
  subnet_id      = each.value.id
}

# Only the local route: no NAT gateway and no endpoint.
resource "aws_route_table" "isolated" {
  vpc_id = aws_vpc.this.id

  tags = merge(var.tags, { Name = "${var.name}-isolated" })
}

resource "aws_route_table_association" "isolated" {
  for_each = aws_subnet.isolated

  route_table_id = aws_route_table.isolated.id
  subnet_id      = each.value.id
}
