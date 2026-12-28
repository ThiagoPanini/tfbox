mock_provider "aws" {}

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
  target          = aws_route_table.private["us-east-1b"]
  override_during = plan
  values          = { id = "rtb-private-b" }
}

override_resource {
  target          = aws_vpc_endpoint.gateway["s3"]
  override_during = plan
  values          = { id = "vpce-s3", prefix_list_id = "pl-s3" }
}

override_resource {
  target          = aws_vpc_endpoint.gateway["dynamodb"]
  override_during = plan
  values          = { id = "vpce-dynamodb", prefix_list_id = "pl-dynamodb" }
}

override_resource {
  target          = aws_vpc.this
  override_during = plan
  values          = { id = "vpc-1" }
}

override_resource {
  target          = aws_security_group.endpoints
  override_during = plan
  values          = { id = "sg-endpoints" }
}

override_resource {
  target          = aws_subnet.private["us-east-1a"]
  override_during = plan
  values          = { id = "subnet-private-a" }
}

override_resource {
  target          = aws_subnet.private["us-east-1b"]
  override_during = plan
  values          = { id = "subnet-private-b" }
}

# AWS gives several names to an endpoint: the one of every zone, one of each zone and, with private DNS,
# the usual one of the service.
override_resource {
  target          = aws_vpc_endpoint.interface["secretsmanager"]
  override_during = plan
  values = {
    id = "vpce-secretsmanager"
    dns_entry = [
      { dns_name = "vpce-secretsmanager.secretsmanager.us-east-1.vpce.amazonaws.com", hosted_zone_id = "Z-regional" },
      { dns_name = "vpce-secretsmanager-us-east-1a.secretsmanager.us-east-1.vpce.amazonaws.com", hosted_zone_id = "Z-regional" },
      { dns_name = "secretsmanager.us-east-1.amazonaws.com", hosted_zone_id = "Z-private" },
    ]
  }
}

override_resource {
  target          = aws_vpc_endpoint.interface["notebook"]
  override_during = plan
  values = {
    id = "vpce-notebook"
    dns_entry = [
      { dns_name = "vpce-notebook.notebook.us-east-1.vpce.sagemaker.aws", hosted_zone_id = "Z-notebook" },
      { dns_name = "vpce-notebook-us-east-1b.notebook.us-east-1.vpce.sagemaker.aws", hosted_zone_id = "Z-notebook" },
    ]
  }
}

variables {
  name               = "apps"
  cidr_block         = "10.0.0.0/16"
  availability_zones = ["us-east-1a", "us-east-1b"]
}

run "reaches_s3_and_dynamodb_inside_of_aws_by_default" {
  command = plan

  assert {
    condition = { for service, endpoint in aws_vpc_endpoint.gateway : service => "${endpoint.vpc_endpoint_type} ${endpoint.service_name} ${endpoint.tags.Name}" } == {
      dynamodb = "Gateway com.amazonaws.us-east-1.dynamodb apps-dynamodb"
      s3       = "Gateway com.amazonaws.us-east-1.s3 apps-s3"
    }
    error_message = "The free endpoints of S3 and DynamoDB of the region of the zones must be on."
  }

  # Never the table of the isolated subnets, which have no way out.
  assert {
    condition = { for key, association in aws_vpc_endpoint_route_table_association.gateway : key => "${association.vpc_endpoint_id} ${association.route_table_id}" } == {
      "s3/public"                   = "vpce-s3 rtb-public"
      "s3/private-us-east-1a"       = "vpce-s3 rtb-private-a"
      "s3/private-us-east-1b"       = "vpce-s3 rtb-private-b"
      "dynamodb/public"             = "vpce-dynamodb rtb-public"
      "dynamodb/private-us-east-1a" = "vpce-dynamodb rtb-private-a"
      "dynamodb/private-us-east-1b" = "vpce-dynamodb rtb-private-b"
    }
    error_message = "Each free endpoint must be in the public route table and in each private one."
  }

  assert {
    condition     = output.gateway_endpoint_ids == { dynamodb = "vpce-dynamodb", s3 = "vpce-s3" }
    error_message = "The IDs of the endpoints must come out, by service."
  }

  assert {
    condition     = output.gateway_endpoint_prefix_list_ids == { dynamodb = "pl-dynamodb", s3 = "pl-s3" }
    error_message = "The IDs of the prefix lists must come out, by service."
  }
}

run "turns_one_free_endpoint_off" {
  command = plan

  variables {
    gateway_endpoints = { s3 = {} }
  }

  assert {
    condition = (
      keys(aws_vpc_endpoint.gateway) == ["s3"]
      && toset(keys(aws_vpc_endpoint_route_table_association.gateway)) == toset(["s3/public", "s3/private-us-east-1a", "s3/private-us-east-1b"])
    )
    error_message = "Only the endpoint that is asked for must be created."
  }
}

run "turns_both_free_endpoints_off" {
  command = plan

  variables {
    gateway_endpoints = {}
  }

  assert {
    condition     = length(aws_vpc_endpoint.gateway) == 0 && length(aws_vpc_endpoint_route_table_association.gateway) == 0 && length(output.gateway_endpoint_ids) == 0
    error_message = "An empty map must leave no free endpoint."
  }
}

run "rejects_a_paid_service_among_the_free_ones" {
  command = plan

  variables {
    gateway_endpoints = { sqs = {} }
  }

  expect_failures = [var.gateway_endpoints]
}

run "charges_for_no_endpoint_by_default" {
  command = plan

  assert {
    condition = (
      length(aws_vpc_endpoint.interface) == 0 && length(aws_security_group.endpoints) == 0
      && length(aws_vpc_security_group_ingress_rule.endpoints) == 0 && output.endpoint_security_group_id == null
      && length(output.interface_endpoint_ids) == 0 && length(output.interface_endpoint_dns) == 0
    )
    error_message = "There must be no paid endpoint, and no security group for them."
  }
}

run "puts_the_endpoints_of_other_services_in_the_private_subnets" {
  command = plan

  variables {
    interface_endpoints = {
      secretsmanager = {}
      notebook       = { service_name = "aws.sagemaker.us-east-1.notebook", availability_zones = ["us-east-1b"] }
    }
  }

  assert {
    condition = { for service, endpoint in aws_vpc_endpoint.interface : service => "${endpoint.vpc_endpoint_type} ${endpoint.service_name} ${endpoint.tags.Name}" } == {
      notebook       = "Interface aws.sagemaker.us-east-1.notebook apps-notebook"
      secretsmanager = "Interface com.amazonaws.us-east-1.secretsmanager apps-secretsmanager"
    }
    error_message = "The key must be the short name of the service, and service_name must replace the whole name."
  }

  assert {
    condition = (
      aws_vpc_endpoint.interface["secretsmanager"].subnet_ids == toset(["subnet-private-a", "subnet-private-b"])
      && aws_vpc_endpoint.interface["notebook"].subnet_ids == toset(["subnet-private-b"])
    )
    error_message = "An endpoint must be in the private subnets of its zones, which are all of them by default."
  }

  assert {
    condition = alltrue([
      for endpoint in aws_vpc_endpoint.interface :
      endpoint.private_dns_enabled && endpoint.security_group_ids == toset(["sg-endpoints"]) && endpoint.vpc_id == "vpc-1"
    ])
    error_message = "Each endpoint must answer by the usual name of the service and be in the security group of the endpoints."
  }

  assert {
    condition = (
      aws_security_group.endpoints[0].name == "apps-endpoints" && aws_security_group.endpoints[0].tags.Name == "apps-endpoints"
      && aws_security_group.endpoints[0].vpc_id == "vpc-1" && output.endpoint_security_group_id == "sg-endpoints"
    )
    error_message = "The security group of the endpoints must be in the VPC, with the name of the VPC first."
  }

  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.endpoints[0].security_group_id == "sg-endpoints"
      && aws_vpc_security_group_ingress_rule.endpoints[0].ip_protocol == "tcp"
      && aws_vpc_security_group_ingress_rule.endpoints[0].from_port == 443
      && aws_vpc_security_group_ingress_rule.endpoints[0].to_port == 443
      && aws_vpc_security_group_ingress_rule.endpoints[0].cidr_ipv4 == "10.0.0.0/16"
    )
    error_message = "Only HTTPS from the range of the VPC must get into the endpoints."
  }

  assert {
    condition     = output.interface_endpoint_ids == { notebook = "vpce-notebook", secretsmanager = "vpce-secretsmanager" }
    error_message = "The IDs of the endpoints must come out, by the key."
  }

  assert {
    condition = output.interface_endpoint_dns == {
      notebook       = { dns_name = "vpce-notebook.notebook.us-east-1.vpce.sagemaker.aws", zone_id = "Z-notebook" }
      secretsmanager = { dns_name = "vpce-secretsmanager.secretsmanager.us-east-1.vpce.amazonaws.com", zone_id = "Z-regional" }
    }
    error_message = "The name of every zone of each endpoint and the zone of that name must come out, by the key."
  }
}

run "rejects_a_free_service_among_the_paid_ones" {
  command = plan

  variables {
    interface_endpoints = { s3 = {} }
  }

  expect_failures = [var.interface_endpoints]
}

run "rejects_an_endpoint_in_no_zone" {
  command = plan

  variables {
    interface_endpoints = { sqs = { availability_zones = [] } }
  }

  expect_failures = [var.interface_endpoints]
}

run "rejects_an_endpoint_in_a_zone_outside_of_availability_zones" {
  command = plan

  variables {
    interface_endpoints = { sqs = { availability_zones = ["us-east-1c"] } }
  }

  expect_failures = [var.interface_endpoints]
}
