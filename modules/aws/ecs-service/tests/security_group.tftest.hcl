mock_provider "aws" {}

# A mocked provider only makes these up during the apply, and the container needs the region.
override_resource {
  target          = aws_cloudwatch_log_group.this
  override_during = plan
  values          = { arn = "arn:aws:logs:ca-central-1:123456789012:log-group:/ecs/orders", region = "ca-central-1" }
}

variables {
  name               = "orders"
  cluster_arn        = "arn:aws:ecs:ca-central-1:123456789012:cluster/main"
  subnet_ids         = ["subnet-a", "subnet-b"]
  execution_role_arn = "arn:aws:iam::123456789012:role/orders-execution"
  image              = "public.ecr.aws/docker/library/busybox:1.37"
  security_group_ids = ["sg-orders"]
}

# Compared as JSON, where a null has no type.
run "creates_a_security_group_with_the_given_rules" {
  command = plan

  variables {
    security_group = {
      vpc_id = "vpc-main"
      egress_rules = {
        vpc       = { description = "HTTPS to the VPC", ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "10.0.0.0/16" }
        vpc_ipv6  = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv6 = "2001:db8::/56" }
        s3        = { ip_protocol = "tcp", from_port = 443, to_port = 443, prefix_list_id = "pl-s3" }
        inventory = { ip_protocol = "-1", referenced_security_group_id = "sg-inventory" }
      }
      ingress_rules = {
        load_balancer = { description = "From the load balancer", ip_protocol = "tcp", from_port = 8080, to_port = 8090, referenced_security_group_id = "sg-load-balancer" }
      }
    }
  }

  override_resource {
    target          = aws_security_group.this
    override_during = plan
    values          = { id = "sg-created" }
  }

  assert {
    condition     = aws_security_group.this[0].name == "orders" && aws_security_group.this[0].vpc_id == "vpc-main"
    error_message = "The group must have the name of the service and be in the given VPC."
  }

  assert {
    condition = jsonencode({
      for key, rule in aws_vpc_security_group_egress_rule.this : key => [
        rule.security_group_id, rule.description, rule.ip_protocol, rule.from_port, rule.to_port,
        rule.cidr_ipv4, rule.cidr_ipv6, rule.prefix_list_id, rule.referenced_security_group_id,
      ]
      }) == jsonencode({
      vpc       = ["sg-created", "HTTPS to the VPC", "tcp", 443, 443, "10.0.0.0/16", null, null, null]
      vpc_ipv6  = ["sg-created", null, "tcp", 443, 443, null, "2001:db8::/56", null, null]
      s3        = ["sg-created", null, "tcp", 443, 443, null, null, "pl-s3", null]
      inventory = ["sg-created", null, "-1", null, null, null, null, null, "sg-inventory"]
    })
    error_message = "The group must have each egress rule as it was given, and no other."
  }

  assert {
    condition = jsonencode({
      for key, rule in aws_vpc_security_group_ingress_rule.this : key => [
        rule.security_group_id, rule.description, rule.ip_protocol, rule.from_port, rule.to_port,
        rule.cidr_ipv4, rule.cidr_ipv6, rule.prefix_list_id, rule.referenced_security_group_id,
      ]
      }) == jsonencode({
      load_balancer = ["sg-created", "From the load balancer", "tcp", 8080, 8090, null, null, null, "sg-load-balancer"]
    })
    error_message = "The group must have each ingress rule as it was given, and no other."
  }
}

run "puts_the_tasks_in_the_created_group_and_in_the_existing_ones" {
  command = plan

  variables {
    security_group = { vpc_id = "vpc-main", egress_rules = {} }
  }

  override_resource {
    target          = aws_security_group.this
    override_during = plan
    values          = { id = "sg-created" }
  }

  assert {
    condition     = one(aws_ecs_service.this[0].network_configuration).security_groups == toset(["sg-orders", "sg-created"])
    error_message = "The tasks must have the created group next to the existing ones."
  }

  assert {
    condition     = output.security_group_id == "sg-created"
    error_message = "The output must identify the created group."
  }
}

run "creates_no_rule_of_its_own" {
  command = plan

  variables {
    security_group_ids = null
    security_group     = { vpc_id = "vpc-main", egress_rules = {}, ingress_rules = null }
  }

  override_resource {
    target          = aws_security_group.this
    override_during = plan
    values          = { id = "sg-created" }
  }

  assert {
    condition     = length(aws_vpc_security_group_egress_rule.this) == 0 && length(aws_vpc_security_group_ingress_rule.this) == 0
    error_message = "The group must let nothing in or out unless it is given a rule."
  }

  assert {
    condition     = one(aws_ecs_service.this[0].network_configuration).security_groups == toset(["sg-created"])
    error_message = "The created group must be enough, without an existing one."
  }
}

run "tags_the_security_group_and_not_its_rules" {
  command = plan

  variables {
    security_group = {
      vpc_id        = "vpc-main"
      egress_rules  = { all = { ip_protocol = "-1", cidr_ipv4 = "10.0.0.0/16" } }
      ingress_rules = { all = { ip_protocol = "-1", cidr_ipv4 = "10.0.0.0/16" } }
    }
    tags = { team = "orders" }
  }

  assert {
    condition = (
      aws_security_group.this[0].tags == tomap({ team = "orders" }) &&
      aws_vpc_security_group_egress_rule.this["all"].tags == null &&
      aws_vpc_security_group_ingress_rule.this["all"].tags == null
    )
    error_message = "The group must have only the given tags, and its rules must have none."
  }
}

run "rejects_a_service_without_a_security_group" {
  command = plan

  variables {
    security_group_ids = []
  }

  expect_failures = [var.security_group_ids]
}

run "rejects_an_egress_rule_without_a_destination" {
  command = plan

  variables {
    security_group = {
      vpc_id       = "vpc-main"
      egress_rules = { https = { ip_protocol = "tcp", from_port = 443, to_port = 443 } }
    }
  }

  expect_failures = [var.security_group]
}

run "rejects_an_egress_rule_with_two_destinations" {
  command = plan

  variables {
    security_group = {
      vpc_id       = "vpc-main"
      egress_rules = { https = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "10.0.0.0/16", referenced_security_group_id = "sg-inventory" } }
    }
  }

  expect_failures = [var.security_group]
}

run "rejects_an_ingress_rule_without_a_source" {
  command = plan

  variables {
    security_group = {
      vpc_id        = "vpc-main"
      egress_rules  = {}
      ingress_rules = { https = { ip_protocol = "tcp", from_port = 443, to_port = 443 } }
    }
  }

  expect_failures = [var.security_group]
}

run "rejects_an_ingress_rule_with_two_sources" {
  command = plan

  variables {
    security_group = {
      vpc_id        = "vpc-main"
      egress_rules  = {}
      ingress_rules = { https = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "10.0.0.0/16", referenced_security_group_id = "sg-inventory" } }
    }
  }

  expect_failures = [var.security_group]
}
