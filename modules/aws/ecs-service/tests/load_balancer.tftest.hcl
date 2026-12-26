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

run "registers_no_target_group_by_default" {
  command = plan

  # A port alone brings none either.
  variables {
    port = 8080
  }

  assert {
    condition = (
      length(aws_ecs_service.this[0].load_balancer) == 0 &&
      aws_ecs_service.this[0].health_check_grace_period_seconds == null
    )
    error_message = "Without load_balancer, the service must have neither a target group nor a grace period."
  }
}

# Out of the real apply by exclusion: a service has a single target group, and the ones of `complete`
# that are behind a load balancer create theirs, with `rule` and with `listener`.
run "registers_the_tasks_in_the_given_target_group" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      target_group_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067"
    }
  }

  assert {
    condition = (
      one(aws_ecs_service.this[0].load_balancer).target_group_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067" &&
      one(aws_ecs_service.this[0].load_balancer).container_name == "orders" &&
      one(aws_ecs_service.this[0].load_balancer).container_port == 8080
    )
    error_message = "The target group must send the traffic to the port of the container."
  }

  assert {
    condition     = aws_ecs_service.this[0].health_check_grace_period_seconds == 60
    error_message = "The application must have 60 seconds to start by default."
  }

  assert {
    condition = (
      length(aws_lb_target_group.this) == 0 &&
      length(aws_lb_listener_rule.this) == 0 &&
      length(aws_lb_listener.this) == 0 &&
      length(aws_vpc_security_group_ingress_rule.load_balancer) == 0 &&
      length(aws_vpc_security_group_egress_rule.load_balancer) == 0
    )
    error_message = "The caller owns everything about a target group that already exists."
  }

  assert {
    condition     = output.target_group_arn == null && output.target_group_arn_suffix == null && output.listener_rule_arn == null && output.listener_arn == null
    error_message = "The outputs must be null when the module does not create what they identify."
  }
}

run "gives_a_slow_application_more_time_to_start" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      target_group_arn                  = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067"
      health_check_grace_period_seconds = 300
    }
  }

  assert {
    condition     = aws_ecs_service.this[0].health_check_grace_period_seconds == 300
    error_message = "The health checks must only count after the given time."
  }
}

# The load balancers, the HTTPS listener and the security groups are created along with the services here,
# so their IDs are only known after the apply. The plan must not need them to know what it creates.
run "goes_behind_a_load_balancer_created_in_the_same_apply" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix = "tfbox-test-12345-1-es-"
  }

  override_data {
    target = data.aws_subnets.default
    values = { ids = ["subnet-a", "subnet-b"] }
  }

  override_data {
    target = data.aws_vpc.default
    values = { id = "vpc-main", cidr_block = "10.0.0.0/16" }
  }

  override_data {
    target = data.aws_caller_identity.current
    values = { account_id = "123456789012" }
  }

  override_data {
    target = data.aws_region.current
    values = { region = "ca-central-1" }
  }

  assert {
    condition = (
      output.web_name == "tfbox-test-12345-1-es-web" && output.grpc_name == "tfbox-test-12345-1-es-grpc" &&
      output.tcp_name == "tfbox-test-12345-1-es-tcp" && output.site_name == "tfbox-test-12345-1-es-site"
    )
    error_message = "The names of the example must fit the limits of AWS after the prefix the CI gives."
  }
}

run "rejects_a_load_balancer_without_a_port" {
  command = plan

  variables {
    load_balancer = {
      target_group_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067"
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_listener_arn_in_place_of_the_target_group" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      target_group_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_load_balancer_without_a_target_group_a_rule_or_a_listener" {
  command = plan

  variables {
    port          = 8080
    load_balancer = {}
  }

  expect_failures = [var.load_balancer]
}

run "rejects_the_protocol_of_a_target_group_that_already_exists" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      target_group_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067"
      protocol         = "HTTPS"
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_the_protocol_version_of_a_target_group_that_already_exists" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      target_group_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067"
      protocol_version = "GRPC"
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_the_vpc_of_a_target_group_that_already_exists" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      target_group_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067"
      vpc_id           = "vpc-main"
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_the_deregistration_delay_of_a_target_group_that_already_exists" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      target_group_arn     = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067"
      deregistration_delay = 30
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_the_health_check_of_a_target_group_that_already_exists" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      target_group_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067"
      health_check     = { path = "/health" }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_writing_the_rules_of_a_target_group_that_already_exists" {
  command = plan

  variables {
    port           = 8080
    security_group = { vpc_id = "vpc-main", egress_rules = {} }
    load_balancer = {
      target_group_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067"
      security_group   = { id = "sg-load-balancer" }
    }
  }

  expect_failures = [var.load_balancer]
}
