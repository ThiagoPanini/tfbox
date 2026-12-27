mock_provider "aws" {}

variables {
  name = "orders"
}

run "creates_a_cluster_ready_for_fargate_by_default" {
  command = plan

  assert {
    condition     = aws_ecs_cluster.this.name == "orders"
    error_message = "The cluster must have the given name."
  }

  assert {
    condition     = one(aws_ecs_cluster.this.setting) == { name = "containerInsights", value = "disabled" }
    error_message = "Container Insights must be off by default, and sent to AWS as such."
  }

  assert {
    condition     = aws_ecs_cluster_capacity_providers.this.capacity_providers == toset(["FARGATE", "FARGATE_SPOT"])
    error_message = "Both Fargate capacity providers must be associated by default."
  }

  assert {
    condition = one(aws_ecs_cluster_capacity_providers.this.default_capacity_provider_strategy) == {
      capacity_provider = "FARGATE"
      base              = 0
      weight            = 1
    }
    error_message = "A service without a launch type or a strategy must run on FARGATE by default."
  }

  assert {
    condition     = length(aws_service_discovery_private_dns_namespace.this) == 0 && output.namespace_id == null
    error_message = "No list of addresses of the services must be created by default, so the output must be null."
  }
}

run "null_takes_the_defaults" {
  command = plan

  variables {
    container_insights                 = null
    capacity_providers                 = null
    default_capacity_provider_strategy = null
    tags                               = null
  }

  assert {
    condition     = one(aws_ecs_cluster.this.setting).value == "disabled"
    error_message = "Container Insights must not fall back to the default of the account."
  }

  assert {
    condition = (
      aws_ecs_cluster_capacity_providers.this.capacity_providers == toset(["FARGATE", "FARGATE_SPOT"]) &&
      one(aws_ecs_cluster_capacity_providers.this.default_capacity_provider_strategy).capacity_provider == "FARGATE"
    )
    error_message = "The capacity must be the same as when the variables are left out."
  }
}

run "turns_container_insights_on" {
  command = plan

  variables {
    container_insights = "enabled"
  }

  assert {
    condition     = one(aws_ecs_cluster.this.setting).value == "enabled"
    error_message = "The cluster must collect the metrics of Container Insights."
  }
}

run "turns_enhanced_observability_on" {
  command = plan

  variables {
    container_insights = "enhanced"
  }

  assert {
    condition     = one(aws_ecs_cluster.this.setting).value == "enhanced"
    error_message = "The cluster must collect the metrics of Container Insights with enhanced observability."
  }
}

run "splits_the_tasks_between_the_capacity_providers" {
  command = plan

  variables {
    default_capacity_provider_strategy = [
      { capacity_provider = "FARGATE", base = 100000, weight = 1 },
      { capacity_provider = "FARGATE_SPOT", weight = 1000 },
    ]
  }

  assert {
    condition = {
      for item in aws_ecs_cluster_capacity_providers.this.default_capacity_provider_strategy :
      item.capacity_provider => "base ${item.base}, weight ${item.weight}"
      } == {
      FARGATE      = "base 100000, weight 1"
      FARGATE_SPOT = "base 0, weight 1000"
    }
    error_message = "Each capacity provider must have its own base and weight, up to the highest value ECS allows."
  }
}

run "associates_no_capacity_provider_on_request" {
  command = plan

  variables {
    capacity_providers                 = []
    default_capacity_provider_strategy = []
  }

  assert {
    condition = (
      aws_ecs_cluster_capacity_providers.this.cluster_name == "orders" &&
      length(aws_ecs_cluster_capacity_providers.this.capacity_providers) == 0 &&
      length(aws_ecs_cluster_capacity_providers.this.default_capacity_provider_strategy) == 0
    )
    error_message = "The association must exist even when it is empty, to remove what was associated outside the module."
  }
}

run "associates_a_capacity_provider_that_is_not_from_fargate" {
  command = plan

  variables {
    capacity_providers                 = ["orders-ec2"]
    default_capacity_provider_strategy = [{ capacity_provider = "orders-ec2" }]
  }

  assert {
    condition = (
      aws_ecs_cluster_capacity_providers.this.capacity_providers == toset(["orders-ec2"]) &&
      one(aws_ecs_cluster_capacity_providers.this.default_capacity_provider_strategy).capacity_provider == "orders-ec2"
    )
    error_message = "The given capacity providers must replace the ones of Fargate, whatever their names."
  }
}

run "tags_the_cluster" {
  command = plan

  variables {
    tags = { team = "orders" }
  }

  assert {
    condition     = aws_ecs_cluster.this.tags == tomap({ team = "orders" })
    error_message = "The cluster must have the given tags."
  }
}

run "creates_the_list_of_addresses_of_the_services_on_request" {
  command = plan

  variables {
    service_discovery = { name = "shop.internal", vpc_id = "vpc-main" }
    tags              = { team = "orders" }
  }

  override_resource {
    target          = aws_service_discovery_private_dns_namespace.this
    override_during = plan
    values = {
      id = "ns-e4anhexample0004"
    }
  }

  assert {
    condition = (
      aws_service_discovery_private_dns_namespace.this[0].name == "shop.internal" &&
      aws_service_discovery_private_dns_namespace.this[0].vpc == "vpc-main" &&
      aws_service_discovery_private_dns_namespace.this[0].tags == tomap({ team = "orders" })
    )
    error_message = "A private DNS namespace with the given name must be created in the given VPC, with the tags of the module."
  }

  assert {
    condition     = output.namespace_id == "ns-e4anhexample0004"
    error_message = "The output must give the ID that the ecs-service module registers in."
  }
}

run "accepts_a_namespace_of_a_single_label" {
  command = plan

  variables {
    service_discovery = { name = "local", vpc_id = "vpc-main" }
  }

  assert {
    condition     = aws_service_discovery_private_dns_namespace.this[0].name == "local"
    error_message = "A domain name of a single label must be accepted."
  }
}

run "accepts_a_namespace_of_253_characters" {
  command = plan

  variables {
    service_discovery = {
      name   = join(".", [for size in [63, 63, 63, 61] : join("", [for _ in range(size) : "x"])])
      vpc_id = "vpc-main"
    }
  }

  assert {
    condition     = length(aws_service_discovery_private_dns_namespace.this[0].name) == 253
    error_message = "The longest domain name must be accepted."
  }
}

run "identifies_the_cluster_in_the_outputs" {
  command = plan

  override_resource {
    target          = aws_ecs_cluster.this
    override_during = plan
    values = {
      arn = "arn:aws:ecs:ca-central-1:123456789012:cluster/orders"
    }
  }

  assert {
    condition = (
      output.name == "orders" &&
      output.arn == "arn:aws:ecs:ca-central-1:123456789012:cluster/orders"
    )
    error_message = "The outputs must identify the cluster."
  }
}

run "rejects_a_name_with_an_invalid_character" {
  command = plan

  variables {
    name = "orders.api"
  }

  expect_failures = [var.name]
}

run "rejects_a_name_of_256_characters" {
  command = plan

  variables {
    name = join("", [for _ in range(256) : "x"])
  }

  expect_failures = [var.name]
}

run "rejects_an_empty_name" {
  command = plan

  variables {
    name = ""
  }

  expect_failures = [var.name]
}

run "rejects_an_unknown_container_insights_mode" {
  command = plan

  variables {
    container_insights = "on"
  }

  expect_failures = [var.container_insights]
}

run "rejects_a_strategy_with_a_capacity_provider_that_is_not_associated" {
  command = plan

  variables {
    capacity_providers                 = ["FARGATE_SPOT"]
    default_capacity_provider_strategy = [{ capacity_provider = "FARGATE" }]
  }

  expect_failures = [var.default_capacity_provider_strategy]
}

run "rejects_a_strategy_that_repeats_a_capacity_provider" {
  command = plan

  variables {
    default_capacity_provider_strategy = [
      { capacity_provider = "FARGATE", weight = 1 },
      { capacity_provider = "FARGATE", weight = 2 },
    ]
  }

  expect_failures = [var.default_capacity_provider_strategy]
}

run "rejects_a_base_above_100000" {
  command = plan

  variables {
    default_capacity_provider_strategy = [{ capacity_provider = "FARGATE", base = 100001 }]
  }

  expect_failures = [var.default_capacity_provider_strategy]
}

run "rejects_a_negative_base" {
  command = plan

  variables {
    default_capacity_provider_strategy = [{ capacity_provider = "FARGATE", base = -1 }]
  }

  expect_failures = [var.default_capacity_provider_strategy]
}

run "rejects_a_weight_above_1000" {
  command = plan

  variables {
    default_capacity_provider_strategy = [{ capacity_provider = "FARGATE", weight = 1001 }]
  }

  expect_failures = [var.default_capacity_provider_strategy]
}

run "rejects_a_negative_weight" {
  command = plan

  variables {
    default_capacity_provider_strategy = [{ capacity_provider = "FARGATE", weight = -1 }, { capacity_provider = "FARGATE_SPOT", weight = 1 }]
  }

  expect_failures = [var.default_capacity_provider_strategy]
}

run "rejects_a_strategy_with_two_bases" {
  command = plan

  variables {
    default_capacity_provider_strategy = [
      { capacity_provider = "FARGATE", base = 1 },
      { capacity_provider = "FARGATE_SPOT", base = 1 },
    ]
  }

  expect_failures = [var.default_capacity_provider_strategy]
}

run "rejects_a_namespace_that_is_not_a_domain_name" {
  command = plan

  variables {
    service_discovery = { name = "shop internal", vpc_id = "vpc-main" }
  }

  expect_failures = [var.service_discovery]
}

run "rejects_a_namespace_with_a_label_of_64_characters" {
  command = plan

  variables {
    service_discovery = { name = "${join("", [for _ in range(64) : "x"])}.internal", vpc_id = "vpc-main" }
  }

  expect_failures = [var.service_discovery]
}

run "rejects_a_namespace_of_254_characters" {
  command = plan

  variables {
    service_discovery = {
      name   = join(".", [for size in [63, 63, 63, 62] : join("", [for _ in range(size) : "x"])])
      vpc_id = "vpc-main"
    }
  }

  expect_failures = [var.service_discovery]
}

# It comes from an output or a variable without a value.
run "rejects_a_namespace_without_a_name" {
  command = plan

  variables {
    service_discovery = { name = null, vpc_id = "vpc-main" }
  }

  expect_failures = [var.service_discovery]
}
