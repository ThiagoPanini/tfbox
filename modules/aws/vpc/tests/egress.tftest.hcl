mock_provider "aws" {}

# A simulated provider only makes IDs up in the apply, and what is checked here is what points to what.
override_resource {
  target          = aws_vpc.this
  override_during = plan
  values          = { id = "vpc-1" }
}

override_resource {
  target          = aws_internet_gateway.this
  override_during = plan
  values          = { id = "igw-1" }
}

override_resource {
  target          = aws_route_table.public
  override_during = plan
  values          = { id = "rtb-public" }
}

override_resource {
  target          = aws_route_table.isolated
  override_during = plan
  values          = { id = "rtb-isolated" }
}

override_resource {
  target          = aws_route_table.private["us-east-1a"]
  override_during = plan
  values          = { id = "rtb-private-a" }
}

override_resource {
  target          = aws_subnet.public["us-east-1a"]
  override_during = plan
  values          = { id = "subnet-public-a" }
}

override_resource {
  target          = aws_subnet.private["us-east-1a"]
  override_during = plan
  values          = { id = "subnet-private-a" }
}

override_resource {
  target          = aws_subnet.isolated["us-east-1a"]
  override_during = plan
  values          = { id = "subnet-isolated-a" }
}

override_resource {
  target          = aws_route_table.private["us-east-1b"]
  override_during = plan
  values          = { id = "rtb-private-b" }
}

override_resource {
  target          = aws_subnet.public["us-east-1b"]
  override_during = plan
  values          = { id = "subnet-public-b" }
}

override_resource {
  target          = aws_subnet.private["us-east-1b"]
  override_during = plan
  values          = { id = "subnet-private-b" }
}

override_resource {
  target          = aws_subnet.isolated["us-east-1b"]
  override_during = plan
  values          = { id = "subnet-isolated-b" }
}

override_resource {
  target          = aws_route_table.private["us-east-1c"]
  override_during = plan
  values          = { id = "rtb-private-c" }
}

override_resource {
  target          = aws_subnet.public["us-east-1c"]
  override_during = plan
  values          = { id = "subnet-public-c" }
}

override_resource {
  target          = aws_subnet.private["us-east-1c"]
  override_during = plan
  values          = { id = "subnet-private-c" }
}

override_resource {
  target          = aws_subnet.isolated["us-east-1c"]
  override_during = plan
  values          = { id = "subnet-isolated-c" }
}

override_resource {
  target          = aws_eip.nat["us-east-1a"]
  override_during = plan
  values          = { allocation_id = "eipalloc-a" }
}

override_resource {
  target          = aws_nat_gateway.this["us-east-1a"]
  override_during = plan
  values          = { id = "nat-a", public_ip = "203.0.113.1" }
}

override_resource {
  target          = aws_eip.nat["us-east-1b"]
  override_during = plan
  values          = { allocation_id = "eipalloc-b" }
}

override_resource {
  target          = aws_nat_gateway.this["us-east-1b"]
  override_during = plan
  values          = { id = "nat-b", public_ip = "203.0.113.2" }
}

override_resource {
  target          = aws_eip.nat["us-east-1c"]
  override_during = plan
  values          = { allocation_id = "eipalloc-c" }
}

override_resource {
  target          = aws_nat_gateway.this["us-east-1c"]
  override_during = plan
  values          = { id = "nat-c", public_ip = "203.0.113.3" }
}

variables {
  name               = "apps"
  cidr_block         = "10.0.0.0/16"
  availability_zones = ["us-east-1a", "us-east-1b", "us-east-1c"]
}

run "routes_the_public_subnets_to_the_internet_gateway" {
  command = plan

  assert {
    condition     = aws_internet_gateway.this.vpc_id == "vpc-1" && output.internet_gateway_id == "igw-1"
    error_message = "The VPC must have an internet gateway."
  }

  assert {
    condition = (
      aws_route.public_internet.route_table_id == "rtb-public" && aws_route.public_internet.gateway_id == "igw-1"
      && aws_route.public_internet.destination_cidr_block == "0.0.0.0/0" && output.public_route_table_id == "rtb-public"
    )
    error_message = "The route table of the public subnets must send what is outside of the VPC to the internet gateway."
  }

  assert {
    condition = { for zone, association in aws_route_table_association.public : zone => "${association.subnet_id} ${association.route_table_id}" } == {
      "us-east-1a" = "subnet-public-a rtb-public"
      "us-east-1b" = "subnet-public-b rtb-public"
      "us-east-1c" = "subnet-public-c rtb-public"
    }
    error_message = "Every public subnet must use the public route table."
  }
}

# A table for each zone, even with no NAT gateway: the subnets keep theirs when one comes.
run "gives_each_private_subnet_a_route_table_of_its_own" {
  command = plan

  assert {
    condition = output.private_route_table_ids == {
      "us-east-1a" = "rtb-private-a", "us-east-1b" = "rtb-private-b", "us-east-1c" = "rtb-private-c"
    }
    error_message = "There must be one private route table for each zone, by the name of the zone."
  }

  assert {
    condition = { for zone, association in aws_route_table_association.private : zone => "${association.subnet_id} ${association.route_table_id}" } == {
      "us-east-1a" = "subnet-private-a rtb-private-a"
      "us-east-1b" = "subnet-private-b rtb-private-b"
      "us-east-1c" = "subnet-private-c rtb-private-c"
    }
    error_message = "Every private subnet must use the route table of its zone."
  }
}

run "gives_the_isolated_subnets_a_route_table_with_no_route" {
  command = plan

  assert {
    condition     = output.isolated_route_table_id == "rtb-isolated"
    error_message = "The isolated subnets must have a route table."
  }

  assert {
    condition = { for zone, association in aws_route_table_association.isolated : zone => "${association.subnet_id} ${association.route_table_id}" } == {
      "us-east-1a" = "subnet-isolated-a rtb-isolated"
      "us-east-1b" = "subnet-isolated-b rtb-isolated"
      "us-east-1c" = "subnet-isolated-c rtb-isolated"
    }
    error_message = "Every isolated subnet must use the isolated route table."
  }
}

run "charges_nothing_to_go_out_by_default" {
  command = plan

  assert {
    condition     = length(aws_nat_gateway.this) == 0 && length(aws_eip.nat) == 0 && length(aws_route.private_nat) == 0 && length(output.nat_public_ips) == 0
    error_message = "There must be no NAT gateway, no Elastic IP and no route of the private subnets to the internet."
  }
}

run "shares_one_nat_gateway_with_every_zone" {
  command = plan

  variables {
    nat_gateways = { "us-east-1b" = {} }
  }

  assert {
    condition = (
      length(aws_nat_gateway.this) == 1 && aws_nat_gateway.this["us-east-1b"].subnet_id == "subnet-public-b"
      && aws_eip.nat["us-east-1b"].domain == "vpc" && aws_nat_gateway.this["us-east-1b"].allocation_id == "eipalloc-b"
    )
    error_message = "The NAT gateway must be in the public subnet of its zone, with an Elastic IP of its own."
  }

  assert {
    condition = { for zone, route in aws_route.private_nat : zone => "${route.route_table_id} ${route.destination_cidr_block} ${route.nat_gateway_id}" } == {
      "us-east-1a" = "rtb-private-a 0.0.0.0/0 nat-b"
      "us-east-1b" = "rtb-private-b 0.0.0.0/0 nat-b"
      "us-east-1c" = "rtb-private-c 0.0.0.0/0 nat-b"
    }
    error_message = "Every private route table must go out through the only NAT gateway."
  }

  assert {
    condition     = output.nat_public_ips == { "us-east-1b" = "203.0.113.2" }
    error_message = "The public address of the NAT gateway must come out, by zone."
  }
}

# The order of availability_zones must not change which NAT gateway a zone uses, or its public address.
run "sends_a_zone_without_a_nat_gateway_to_the_first_in_alphabetical_order" {
  command = plan

  variables {
    availability_zones = ["us-east-1c", "us-east-1b", "us-east-1a"]
    nat_gateways       = { "us-east-1c" = {}, "us-east-1b" = {} }
  }

  assert {
    condition = { for zone, route in aws_route.private_nat : zone => route.nat_gateway_id } == {
      "us-east-1a" = "nat-b"
      "us-east-1b" = "nat-b"
      "us-east-1c" = "nat-c"
    }
    error_message = "A zone with a NAT gateway must use its own, and the others the first one in alphabetical order."
  }
}

# Left out of the real apply: cost, since a NAT gateway in each zone creates the same resources as one.
run "creates_a_nat_gateway_in_each_zone_listed" {
  command = plan

  variables {
    nat_gateways = { "us-east-1a" = {}, "us-east-1b" = {}, "us-east-1c" = {} }
  }

  assert {
    condition = { for zone, route in aws_route.private_nat : zone => route.nat_gateway_id } == {
      "us-east-1a" = "nat-a"
      "us-east-1b" = "nat-b"
      "us-east-1c" = "nat-c"
    }
    error_message = "Each zone must go out through its own NAT gateway."
  }
}

run "uses_an_elastic_ip_of_your_own" {
  command = plan

  variables {
    nat_gateways = {
      "us-east-1a" = { elastic_ip = { allocation_id = "eipalloc-0123456789abcdef0" } }
      "us-east-1b" = {}
    }
  }

  assert {
    condition     = aws_nat_gateway.this["us-east-1a"].allocation_id == "eipalloc-0123456789abcdef0" && keys(aws_eip.nat) == ["us-east-1b"]
    error_message = "The module must create an Elastic IP only for the NAT gateway that was given none."
  }
}

run "rejects_a_nat_gateway_outside_of_availability_zones" {
  command = plan

  variables {
    nat_gateways = { "us-east-1d" = {} }
  }

  expect_failures = [var.nat_gateways]
}

run "rejects_an_address_in_place_of_the_id_of_the_elastic_ip" {
  command = plan

  variables {
    nat_gateways = { "us-east-1a" = { elastic_ip = { allocation_id = "203.0.113.10" } } }
  }

  expect_failures = [var.nat_gateways]
}
