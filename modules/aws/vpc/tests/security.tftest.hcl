mock_provider "aws" {}

override_resource {
  target          = aws_vpc.this
  override_during = plan
  values          = { id = "vpc-1", arn = "arn:aws:ec2:us-east-1:123456789012:vpc/vpc-1" }
}

variables {
  name               = "apps"
  cidr_block         = "10.0.0.0/16"
  availability_zones = ["us-east-1a", "us-east-1b"]
}

# A resource created in the VPC without a security group of its own gets the default one.
run "empties_the_default_security_group" {
  command = plan

  assert {
    condition = (
      aws_default_security_group.this.vpc_id == "vpc-1"
      && length(aws_default_security_group.this.ingress) == 0 && length(aws_default_security_group.this.egress) == 0
    )
    error_message = "The default security group of the VPC must let nothing in and nothing out."
  }
}

run "gives_no_public_address_by_itself" {
  command = plan

  assert {
    condition = alltrue([
      for subnet in concat(values(aws_subnet.public), values(aws_subnet.private), values(aws_subnet.isolated)) :
      subnet.map_public_ip_on_launch == false
    ])
    error_message = "No subnet must give a public address to what is created in it."
  }
}

# Endpoints with private DNS depend on both.
run "turns_on_the_dns_of_the_vpc" {
  command = plan

  assert {
    condition     = aws_vpc.this.enable_dns_support && aws_vpc.this.enable_dns_hostnames
    error_message = "DNS resolution and DNS host names must be on."
  }

  assert {
    condition     = output.vpc_id == "vpc-1" && output.arn == "arn:aws:ec2:us-east-1:123456789012:vpc/vpc-1" && output.cidr_block == "10.0.0.0/16"
    error_message = "The ID, the ARN and the range of the VPC must come out."
  }
}

run "names_everything_after_the_vpc" {
  command = plan

  variables {
    nat_gateways        = { "us-east-1a" = {} }
    interface_endpoints = { sqs = {} }
    tags                = { team = "payments", Name = "ignored" }
  }

  assert {
    condition = (
      aws_vpc.this.tags == tomap({ Name = "apps", team = "payments" })
      && aws_internet_gateway.this.tags == tomap({ Name = "apps", team = "payments" })
      && aws_default_security_group.this.tags == tomap({ Name = "apps-default", team = "payments" })
    )
    error_message = "The VPC, its internet gateway and its default security group must have the name and the tags."
  }

  assert {
    condition = (
      { for zone, subnet in aws_subnet.public : zone => subnet.tags.Name } == { "us-east-1a" = "apps-public-us-east-1a", "us-east-1b" = "apps-public-us-east-1b" }
      && { for zone, subnet in aws_subnet.private : zone => subnet.tags.Name } == { "us-east-1a" = "apps-private-us-east-1a", "us-east-1b" = "apps-private-us-east-1b" }
      && { for zone, subnet in aws_subnet.isolated : zone => subnet.tags.Name } == { "us-east-1a" = "apps-isolated-us-east-1a", "us-east-1b" = "apps-isolated-us-east-1b" }
    )
    error_message = "Each subnet must have the layer and the zone in its name."
  }

  assert {
    condition = (
      aws_route_table.public.tags.Name == "apps-public"
      && { for zone, table in aws_route_table.private : zone => table.tags.Name } == { "us-east-1a" = "apps-private-us-east-1a", "us-east-1b" = "apps-private-us-east-1b" }
      && aws_route_table.isolated.tags.Name == "apps-isolated"
    )
    error_message = "Each route table must have the layer, and the private ones the zone, in its name."
  }

  assert {
    condition     = aws_nat_gateway.this["us-east-1a"].tags.Name == "apps-nat-us-east-1a" && aws_eip.nat["us-east-1a"].tags.Name == "apps-nat-us-east-1a"
    error_message = "A NAT gateway and its Elastic IP must have the zone in their name."
  }

  assert {
    condition = (
      aws_vpc_endpoint.gateway["s3"].tags.Name == "apps-s3" && aws_vpc_endpoint.interface["sqs"].tags.Name == "apps-sqs"
      && aws_security_group.endpoints[0].name == "apps-endpoints" && aws_security_group.endpoints[0].tags.Name == "apps-endpoints"
      && aws_vpc_security_group_ingress_rule.endpoints[0].tags.Name == "apps-endpoints"
    )
    error_message = "An endpoint must have its service in its name, and their security group and its rule must be named too."
  }

  assert {
    condition = alltrue([
      for tags in concat(
        [for subnet in concat(values(aws_subnet.public), values(aws_subnet.private), values(aws_subnet.isolated)) : subnet.tags],
        [aws_route_table.public.tags, aws_route_table.isolated.tags],
        [for table in values(aws_route_table.private) : table.tags],
        [aws_nat_gateway.this["us-east-1a"].tags, aws_eip.nat["us-east-1a"].tags],
        [aws_vpc_endpoint.gateway["s3"].tags, aws_vpc_endpoint.gateway["dynamodb"].tags, aws_vpc_endpoint.interface["sqs"].tags],
        [aws_security_group.endpoints[0].tags, aws_vpc_security_group_ingress_rule.endpoints[0].tags],
      ) : tags.team == "payments"
    ])
    error_message = "Everything with tags must take the given ones."
  }
}

run "rejects_a_name_with_a_space" {
  command = plan

  variables {
    name = "my network"
  }

  expect_failures = [var.name]
}

# The names of the zones of this region point to the IDs below in the account of the tests only. Another
# account may give the same name to another zone, which is why the module reads the IDs.
run "warns_about_a_zone_that_private_integrations_refuse" {
  command = plan

  variables {
    availability_zones = ["ca-central-1a", "ca-central-1d"]
  }

  override_data {
    target = data.aws_availability_zones.region
    values = {
      names    = ["ca-central-1a", "ca-central-1b", "ca-central-1d"]
      zone_ids = ["cac1-az1", "cac1-az2", "cac1-az4"]
    }
  }

  expect_failures = [check.zones_of_private_integrations]
}

run "does_not_warn_about_a_zone_that_was_not_chosen" {
  command = plan

  variables {
    availability_zones = ["ca-central-1a", "ca-central-1b"]
  }

  override_data {
    target = data.aws_availability_zones.region
    values = {
      names    = ["ca-central-1a", "ca-central-1b", "ca-central-1d"]
      zone_ids = ["cac1-az1", "cac1-az2", "cac1-az4"]
    }
  }
}
