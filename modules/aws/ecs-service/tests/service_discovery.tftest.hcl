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

  # What service_discovery requires, so that each run that rejects a value only rejects that one.
  port         = 8080
  health_check = { command = ["CMD", "/server", "health"] }
}

run "registers_the_tasks_nowhere_by_default" {
  command = plan

  assert {
    condition = (
      length(aws_service_discovery_service.this) == 0 &&
      length(aws_ecs_service.this[0].service_registries) == 0
    )
    error_message = "Without service_discovery, no Cloud Map service must be created, and the tasks must be registered nowhere."
  }

  assert {
    condition     = output.service_discovery_arn == null
    error_message = "The output must be null without service_discovery."
  }
}

run "registers_each_task_in_a_cloud_map_service_of_the_namespace" {
  command = plan

  variables {
    service_discovery = { namespace_id = "ns-e4anhexample0004" }
    tags              = { team = "orders" }
  }

  override_resource {
    target          = aws_service_discovery_service.this
    override_during = plan
    values          = { arn = "arn:aws:servicediscovery:ca-central-1:123456789012:service/srv-orders" }
  }

  assert {
    condition = (
      aws_service_discovery_service.this[0].name == "orders" &&
      one(aws_service_discovery_service.this[0].dns_config).namespace_id == "ns-e4anhexample0004" &&
      aws_service_discovery_service.this[0].tags == tomap({ team = "orders" })
    )
    error_message = "The Cloud Map service must have the name of the service, be in the given namespace and have the tags."
  }

  assert {
    condition = (
      one(aws_service_discovery_service.this[0].dns_config).routing_policy == "MULTIVALUE" &&
      one(one(aws_service_discovery_service.this[0].dns_config).dns_records).type == "SRV" &&
      one(one(aws_service_discovery_service.this[0].dns_config).dns_records).ttl == 10
    )
    error_message = "Each task must have an SRV record, which has the port along with the address."
  }

  # Without this block, the provider plans to recreate the Cloud Map service on every plan.
  assert {
    condition     = one(aws_service_discovery_service.this[0].health_check_custom_config).failure_threshold == 1
    error_message = "ECS must report the health of each task, with the only threshold that AWS takes."
  }

  # AWS does not delete a service that still has instances.
  assert {
    condition     = aws_service_discovery_service.this[0].force_destroy
    error_message = "The Cloud Map service must be deletable with the instances that are left in it."
  }

  # Compared as JSON, where a null has no type.
  assert {
    condition = jsonencode(one(aws_ecs_service.this[0].service_registries)) == jsonencode({
      registry_arn   = "arn:aws:servicediscovery:ca-central-1:123456789012:service/srv-orders"
      container_name = "orders"
      container_port = 8080
      port           = null
    })
    error_message = "ECS must register each task with the port of the container."
  }

  assert {
    condition     = output.service_discovery_arn == "arn:aws:servicediscovery:ca-central-1:123456789012:service/srv-orders"
    error_message = "The output must give the ARN of the Cloud Map service, which an HTTP API takes as a destination."
  }
}

# Compared as JSON, where a null has no type.
run "writes_the_two_rules_that_let_the_caller_reach_the_tasks" {
  command = plan

  variables {
    security_group_ids = null
    security_group     = { vpc_id = "vpc-main", egress_rules = {} }

    service_discovery = { namespace_id = "ns-e4anhexample0004", security_group = { id = "sg-api" } }
  }

  override_resource {
    target          = aws_security_group.this
    override_during = plan
    values          = { id = "sg-created" }
  }

  assert {
    condition = jsonencode({
      for key, rule in aws_vpc_security_group_ingress_rule.service_discovery : key => [
        rule.security_group_id, rule.ip_protocol, rule.from_port, rule.to_port, rule.referenced_security_group_id,
      ]
    }) == jsonencode({ "8080" = ["sg-created", "tcp", 8080, 8080, "sg-api"] })
    error_message = "The group of the service must let in the group of the caller, on the port of the container alone."
  }

  assert {
    condition = jsonencode({
      for key, rule in aws_vpc_security_group_egress_rule.service_discovery : key => [
        rule.security_group_id, rule.ip_protocol, rule.from_port, rule.to_port, rule.referenced_security_group_id,
      ]
    }) == jsonencode({ "8080" = ["sg-api", "tcp", 8080, 8080, "sg-created"] })
    error_message = "The group of the caller must be let out to the tasks, on the port of the container alone."
  }
}

run "writes_no_rule_without_the_group_of_the_caller" {
  command = plan

  variables {
    security_group_ids = null
    security_group     = { vpc_id = "vpc-main", egress_rules = {} }

    service_discovery = { namespace_id = "ns-e4anhexample0004" }
  }

  assert {
    condition = (
      length(aws_vpc_security_group_ingress_rule.service_discovery) == 0 &&
      length(aws_vpc_security_group_egress_rule.service_discovery) == 0
    )
    error_message = "Without service_discovery.security_group, the rules are the ones of the caller."
  }
}

# The longest label of a domain name.
run "registers_a_service_whose_name_has_63_characters" {
  command = plan

  variables {
    name              = join("", [for _ in range(63) : "x"])
    service_discovery = { namespace_id = "ns-e4anhexample0004" }
  }

  assert {
    condition     = length(aws_service_discovery_service.this[0].name) == 63
    error_message = "A name of 63 characters must be accepted."
  }
}

# The plan is the proof: it fails on a cycle if more than the discovery waits for the group of the caller.
run "accepts_two_services_that_call_each_other" {
  command = plan

  module {
    source = "./tests/mutual"
  }
}

run "rejects_service_discovery_without_a_port" {
  command = plan

  variables {
    port              = null
    service_discovery = { namespace_id = "ns-e4anhexample0004" }
  }

  expect_failures = [var.service_discovery]
}

run "rejects_service_discovery_without_a_health_check" {
  command = plan

  variables {
    health_check      = null
    service_discovery = { namespace_id = "ns-e4anhexample0004" }
  }

  expect_failures = [var.service_discovery]
}

run "rejects_a_name_with_an_underscore_with_service_discovery" {
  command = plan

  variables {
    name              = "orders_api"
    service_discovery = { namespace_id = "ns-e4anhexample0004" }
  }

  expect_failures = [var.service_discovery]
}

run "rejects_a_name_of_64_characters_with_service_discovery" {
  command = plan

  variables {
    name              = join("", [for _ in range(64) : "x"])
    service_discovery = { namespace_id = "ns-e4anhexample0004" }
  }

  expect_failures = [var.service_discovery]
}

run "rejects_a_name_that_ends_in_a_hyphen_with_service_discovery" {
  command = plan

  variables {
    name              = "orders-"
    service_discovery = { namespace_id = "ns-e4anhexample0004" }
  }

  expect_failures = [var.service_discovery]
}

run "rejects_the_name_of_a_namespace_in_place_of_its_id" {
  command = plan

  variables {
    service_discovery = { namespace_id = "shop.internal" }
  }

  expect_failures = [var.service_discovery]
}

# A cluster without service_discovery gives a null namespace_id.
run "rejects_service_discovery_without_a_namespace" {
  command = plan

  variables {
    service_discovery = { namespace_id = null }
  }

  expect_failures = [var.service_discovery]
}

run "rejects_writing_the_rules_of_a_caller_without_the_group_of_the_service" {
  command = plan

  variables {
    service_discovery = { namespace_id = "ns-e4anhexample0004", security_group = { id = "sg-api" } }
  }

  expect_failures = [var.service_discovery]
}

run "rejects_a_group_of_the_caller_without_an_id" {
  command = plan

  variables {
    security_group_ids = null
    security_group     = { vpc_id = "vpc-main", egress_rules = {} }
    service_discovery  = { namespace_id = "ns-e4anhexample0004", security_group = { id = null } }
  }

  expect_failures = [var.service_discovery]
}
