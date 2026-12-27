mock_provider "aws" {}

# A mocked provider only makes these up during the apply, and the container needs the region.
override_resource {
  target          = aws_cloudwatch_log_group.this
  override_during = plan
  values          = { arn = "arn:aws:logs:ca-central-1:123456789012:log-group:/ecs/orders", region = "ca-central-1" }
}

override_resource {
  target          = aws_ecr_repository.this
  override_during = plan
  values = {
    arn            = "arn:aws:ecr:ca-central-1:123456789012:repository/orders"
    repository_url = "123456789012.dkr.ecr.ca-central-1.amazonaws.com/orders"
  }
}

variables {
  name               = "orders"
  cluster_arn        = "arn:aws:ecs:ca-central-1:123456789012:cluster/main"
  subnet_ids         = ["subnet-a", "subnet-b"]
  execution_role_arn = "arn:aws:iam::123456789012:role/orders-execution"
  image              = "public.ecr.aws/docker/library/busybox:1.37"
  security_group_ids = ["sg-orders"]

  # Not a variable of the module: the runs of a service behind an Application Load Balancer share it.
  listener_rule = {
    listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
    hosts        = ["orders.example.com"]
  }

  # Not a variable of the module: only the two runs that compare the two service blocks use it.
  service_arguments = {
    name                       = "orders"
    cluster                    = "arn:aws:ecs:ca-central-1:123456789012:cluster/main"
    task_definition            = "arn:aws:ecs:ca-central-1:123456789012:task-definition/orders:7"
    capacity_provider_strategy = [{ capacity_provider = "FARGATE_SPOT", base = 1, weight = 2 }]
    force_new_deployment       = true

    network_configuration = [{
      subnets          = ["subnet-a", "subnet-b"]
      security_groups  = ["sg-orders"]
      assign_public_ip = true
    }]

    enable_execute_command = true

    load_balancer = [{
      target_group_arn       = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067"
      container_name         = "orders"
      container_port         = 8080
      elb_name               = null
      advanced_configuration = []
    }]

    health_check_grace_period_seconds = 120

    service_registries = [{
      registry_arn   = "arn:aws:servicediscovery:ca-central-1:123456789012:service/srv-orders"
      container_name = "orders"
      container_port = 8080
      port           = null
    }]

    platform_version              = "LATEST"
    availability_zone_rebalancing = "ENABLED"

    deployment_configuration = [{
      strategy             = "ROLLING"
      bake_time_in_minutes = "0"
      canary_configuration = []
      lifecycle_hook       = []
      linear_configuration = []
    }]

    deployment_minimum_healthy_percent = 100
    deployment_maximum_percent         = 200
    deployment_circuit_breaker         = [{ enable = true, rollback = true }]

    wait_for_steady_state   = false
    enable_ecs_managed_tags = true
    propagate_tags          = "SERVICE"
    tags                    = { team = "orders" }
  }
}

run "creates_a_fargate_service_with_its_task_definition_and_log_group_by_default" {
  command = plan

  assert {
    condition     = length(aws_ecs_service.this) == 1 && length(aws_ecs_service.autoscaled) == 0
    error_message = "Terraform must own the number of tasks by default."
  }

  assert {
    condition = (
      aws_ecs_service.this[0].name == "orders" &&
      aws_ecs_service.this[0].cluster == "arn:aws:ecs:ca-central-1:123456789012:cluster/main" &&
      aws_ecs_service.this[0].desired_count == 1
    )
    error_message = "One task must run in the given cluster by default."
  }

  assert {
    condition = one(aws_ecs_service.this[0].capacity_provider_strategy) == {
      capacity_provider = "FARGATE"
      base              = 0
      weight            = 1
    }
    error_message = "The service must run on FARGATE by default, and never inherit the strategy of the cluster."
  }

  assert {
    condition = (
      aws_ecs_task_definition.this.requires_compatibilities == toset(["FARGATE"]) &&
      aws_ecs_task_definition.this.network_mode == "awsvpc" &&
      aws_ecs_task_definition.this.cpu == "256" &&
      aws_ecs_task_definition.this.memory == "512" &&
      one(aws_ecs_task_definition.this.runtime_platform) == { operating_system_family = "LINUX", cpu_architecture = "X86_64" }
    )
    error_message = "The task must be the smallest of Fargate, on Linux and X86_64, by default."
  }

  assert {
    condition = (
      aws_ecs_task_definition.this.execution_role_arn == "arn:aws:iam::123456789012:role/orders-execution" &&
      aws_ecs_task_definition.this.task_role_arn == null
    )
    error_message = "The container must have no AWS credentials unless it is given a role."
  }

  assert {
    condition     = aws_ecs_service.this[0].enable_execute_command == false
    error_message = "Nobody may open a terminal in the container by default."
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.retention_in_days == 30
    error_message = "The logs must expire after 30 days by default."
  }
}

run "gives_the_same_name_to_the_service_the_family_and_the_container" {
  command = plan

  assert {
    condition = (
      aws_ecs_service.this[0].name == "orders" &&
      aws_ecs_task_definition.this.family == "orders" &&
      jsondecode(aws_ecs_task_definition.this.container_definitions)[0].name == "orders" &&
      aws_cloudwatch_log_group.this.name == "/ecs/orders"
    )
    error_message = "Every name must be the given one, and the log group must only add the prefix of ECS to it."
  }
}

# The whole definition, because a key that AWS does not send back recreates the
# task definition on every plan. An option left out must not add a key here.
run "defines_a_read_only_container_with_a_writable_tmp_by_default" {
  command = plan

  assert {
    condition = jsondecode(aws_ecs_task_definition.this.container_definitions) == [{
      name                   = "orders"
      image                  = "public.ecr.aws/docker/library/busybox:1.37"
      readonlyRootFilesystem = true
      stopTimeout            = 30
      linuxParameters = {
        tmpfs = [{ containerPath = "/tmp", size = 64 }]
      }
      logConfiguration = {
        logDriver = "awslogs"
        options = {
          awslogs-group         = "/ecs/orders"
          awslogs-region        = "ca-central-1"
          awslogs-stream-prefix = "ecs"
          mode                  = "non-blocking"
          max-buffer-size       = "10m"
        }
      }
    }]
    error_message = "The container must have a read-only disk, 64 MiB of /tmp in memory and logs that never block it."
  }
}

run "replaces_the_tasks_without_a_gap_and_goes_back_when_a_deployment_fails" {
  command = plan

  assert {
    condition = (
      one(aws_ecs_service.this[0].deployment_configuration).strategy == "ROLLING" &&
      aws_ecs_service.this[0].deployment_minimum_healthy_percent == 100 &&
      aws_ecs_service.this[0].deployment_maximum_percent == 200 &&
      one(aws_ecs_service.this[0].deployment_circuit_breaker) == { enable = true, rollback = true }
    )
    error_message = "New tasks must start before the old ones stop, and a deployment that fails must be rolled back."
  }

  assert {
    condition     = aws_ecs_service.this[0].wait_for_steady_state
    error_message = "The apply must wait for the deployment by default."
  }

  assert {
    condition     = aws_ecs_service.this[0].force_new_deployment
    error_message = "The provider refuses to change the capacity provider strategy without a forced deployment."
  }

  assert {
    condition = (
      aws_ecs_service.this[0].availability_zone_rebalancing == "ENABLED" &&
      aws_ecs_service.this[0].platform_version == "LATEST"
    )
    error_message = "What AWS keeps when it is left out must be sent, so that a change made outside Terraform shows up."
  }
}

run "keeps_the_tasks_private_by_default" {
  command = plan

  assert {
    condition = (
      one(aws_ecs_service.this[0].network_configuration).subnets == toset(["subnet-a", "subnet-b"]) &&
      one(aws_ecs_service.this[0].network_configuration).security_groups == toset(["sg-orders"]) &&
      one(aws_ecs_service.this[0].network_configuration).assign_public_ip == false
    )
    error_message = "The tasks must be in the given subnets and security groups, without a public IP address."
  }
}

# Out of the real apply for being a security boundary: without a public IP
# address, no task of a test reaches the internet, and the test role denies one.
run "gives_the_tasks_a_public_ip_address_on_request" {
  command = plan

  variables {
    assign_public_ip = true
  }

  assert {
    condition     = one(aws_ecs_service.this[0].network_configuration).assign_public_ip
    error_message = "The tasks must have a public IP address."
  }
}

run "applies_the_task_settings" {
  command = plan

  variables {
    cpu                   = 32768
    memory                = 249856
    cpu_architecture      = "ARM64"
    task_role_arn         = "arn:aws:iam::123456789012:role/orders-task"
    desired_count         = 0
    wait_for_steady_state = false
  }

  assert {
    condition = (
      aws_ecs_task_definition.this.cpu == "32768" &&
      aws_ecs_task_definition.this.memory == "249856" &&
      one(aws_ecs_task_definition.this.runtime_platform).cpu_architecture == "ARM64" &&
      aws_ecs_task_definition.this.task_role_arn == "arn:aws:iam::123456789012:role/orders-task"
    )
    error_message = "The task must accept the largest size of Fargate, the other architecture and a role."
  }

  assert {
    condition     = aws_ecs_service.this[0].desired_count == 0 && !aws_ecs_service.this[0].wait_for_steady_state
    error_message = "The service must accept no task at all, and an apply that does not wait."
  }
}

run "splits_the_tasks_between_the_capacity_providers" {
  command = plan

  variables {
    capacity_provider_strategy = [
      { capacity_provider = "FARGATE", base = 100000, weight = 1 },
      { capacity_provider = "FARGATE_SPOT", weight = 1000 },
    ]
  }

  assert {
    condition = {
      for item in aws_ecs_service.this[0].capacity_provider_strategy :
      item.capacity_provider => "base ${item.base}, weight ${item.weight}"
      } == {
      FARGATE      = "base 100000, weight 1"
      FARGATE_SPOT = "base 0, weight 1000"
    }
    error_message = "Each capacity provider must have its own base and weight, up to the highest value ECS allows."
  }
}

run "keeps_logs_forever_only_on_request" {
  command = plan

  variables {
    log_retention_in_days = 0
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.retention_in_days == 0
    error_message = "The logs must never expire."
  }
}

# Out of the real apply for being a security boundary: the test role creates no key.
run "encrypts_the_logs_with_the_given_key" {
  command = plan

  variables {
    log_kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555"
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555"
    error_message = "The log group must use the given key."
  }
}

# Terraform has no way to share the arguments of the two service blocks, and one that is missing in a
# block changes the service of whoever uses that mode. These two runs expect the same service from
# both. An option that is off by default is only compared if both of them turn it on.
run "sends_every_argument_to_a_service_with_a_fixed_number_of_tasks" {
  command = plan

  variables {
    task_role_arn              = "arn:aws:iam::123456789012:role/orders-task"
    capacity_provider_strategy = [{ capacity_provider = "FARGATE_SPOT", base = 1, weight = 2 }]
    port                       = 8080
    readonly_root_filesystem   = false
    enable_execute_command     = true
    assign_public_ip           = true
    wait_for_steady_state      = false
    tags                       = { team = "orders" }

    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check_grace_period_seconds = 120 }

    health_check      = { command = ["CMD", "/server", "health"] }
    service_discovery = { namespace_id = "ns-e4anhexample0004" }
  }

  override_resource {
    target          = aws_ecs_service.this
    override_during = plan
    values          = { deployment_configuration = { bake_time_in_minutes = "0" } }
  }

  override_resource {
    target          = aws_ecs_task_definition.this
    override_during = plan
    values          = { arn = "arn:aws:ecs:ca-central-1:123456789012:task-definition/orders:7" }
  }

  override_resource {
    target          = aws_lb_target_group.this
    override_during = plan
    values          = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067" }
  }

  override_resource {
    target          = aws_service_discovery_service.this
    override_during = plan
    values          = { arn = "arn:aws:servicediscovery:ca-central-1:123456789012:service/srv-orders" }
  }

  assert {
    condition = jsondecode(jsonencode({
      for name, value in aws_ecs_service.this[0] : name => value
      if !contains(["arn", "desired_count", "iam_role", "id", "launch_type", "region", "tags_all"], name) &&
      !contains(["null", "[]", "{}"], jsonencode(value))
    })) == var.service_arguments
    error_message = "The service must have exactly these arguments. A new one goes to the two blocks and to service_arguments."
  }
}

run "sends_the_same_arguments_to_a_service_with_scaling" {
  command = plan

  variables {
    task_role_arn              = "arn:aws:iam::123456789012:role/orders-task"
    capacity_provider_strategy = [{ capacity_provider = "FARGATE_SPOT", base = 1, weight = 2 }]
    port                       = 8080
    readonly_root_filesystem   = false
    enable_execute_command     = true
    assign_public_ip           = true
    wait_for_steady_state      = false
    tags                       = { team = "orders" }

    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check_grace_period_seconds = 120 }

    health_check      = { command = ["CMD", "/server", "health"] }
    service_discovery = { namespace_id = "ns-e4anhexample0004" }

    autoscaling = { min_capacity = 1, max_capacity = 2, cpu_target = 60 }
  }

  override_resource {
    target          = aws_ecs_service.autoscaled
    override_during = plan
    values          = { deployment_configuration = { bake_time_in_minutes = "0" } }
  }

  override_resource {
    target          = aws_ecs_task_definition.this
    override_during = plan
    values          = { arn = "arn:aws:ecs:ca-central-1:123456789012:task-definition/orders:7" }
  }

  override_resource {
    target          = aws_lb_target_group.this
    override_during = plan
    values          = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067" }
  }

  override_resource {
    target          = aws_service_discovery_service.this
    override_during = plan
    values          = { arn = "arn:aws:servicediscovery:ca-central-1:123456789012:service/srv-orders" }
  }

  assert {
    condition = jsondecode(jsonencode({
      for name, value in aws_ecs_service.autoscaled[0] : name => value
      if !contains(["arn", "desired_count", "iam_role", "id", "launch_type", "region", "tags_all"], name) &&
      !contains(["null", "[]", "{}"], jsonencode(value))
    })) == var.service_arguments
    error_message = "The two blocks of the service must have the same arguments, except for the number of tasks."
  }
}

run "tags_every_resource_and_the_tasks" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source" }
    tags  = { team = "orders" }
  }

  assert {
    condition = (
      aws_ecs_service.this[0].tags == tomap({ team = "orders" }) &&
      aws_ecs_task_definition.this.tags == tomap({ team = "orders" }) &&
      aws_cloudwatch_log_group.this.tags == tomap({ team = "orders" }) &&
      aws_ecr_repository.this[0].tags == tomap({ team = "orders" })
    )
    error_message = "Every resource must have the given tags."
  }

  assert {
    condition     = aws_ecs_service.this[0].propagate_tags == "SERVICE" && aws_ecs_service.this[0].enable_ecs_managed_tags
    error_message = "The tasks must have the tags of the service and the ones ECS manages, to split the cost by service."
  }
}

run "null_takes_the_defaults" {
  command = plan

  variables {
    cpu                        = null
    memory                     = null
    cpu_architecture           = null
    desired_count              = null
    capacity_provider_strategy = null
    command                    = null
    environment_variables      = null
    secrets                    = null
    stop_timeout               = null
    readonly_root_filesystem   = null
    writable_paths             = null
    enable_execute_command     = null
    log_retention_in_days      = null
    assign_public_ip           = null
    wait_for_steady_state      = null
    tags                       = null
  }

  assert {
    condition = (
      aws_ecs_service.this[0].desired_count == 1 &&
      aws_ecs_service.this[0].wait_for_steady_state &&
      aws_ecs_service.this[0].enable_execute_command == false &&
      one(aws_ecs_service.this[0].capacity_provider_strategy).capacity_provider == "FARGATE" &&
      one(aws_ecs_service.this[0].network_configuration).assign_public_ip == false
    )
    error_message = "The service must be the same as when the variables are left out."
  }

  assert {
    condition = (
      aws_ecs_task_definition.this.cpu == "256" &&
      aws_ecs_task_definition.this.memory == "512" &&
      one(aws_ecs_task_definition.this.runtime_platform).cpu_architecture == "X86_64" &&
      jsondecode(aws_ecs_task_definition.this.container_definitions)[0].stopTimeout == 30 &&
      jsondecode(aws_ecs_task_definition.this.container_definitions)[0].readonlyRootFilesystem == true &&
      jsondecode(aws_ecs_task_definition.this.container_definitions)[0].linuxParameters.tmpfs[0].size == 64
    )
    error_message = "The task must be the same as when the variables are left out."
  }

  assert {
    condition     = aws_cloudwatch_log_group.this.retention_in_days == 30
    error_message = "The logs must not be kept forever by accident."
  }
}

run "identifies_what_it_creates_in_the_outputs" {
  command = plan

  override_resource {
    target          = aws_ecs_service.this
    override_during = plan
    values          = { arn = "arn:aws:ecs:ca-central-1:123456789012:service/main/orders" }
  }

  override_resource {
    target          = aws_ecs_task_definition.this
    override_during = plan
    values          = { arn = "arn:aws:ecs:ca-central-1:123456789012:task-definition/orders:7" }
  }

  assert {
    condition = (
      output.name == "orders" &&
      output.arn == "arn:aws:ecs:ca-central-1:123456789012:service/main/orders"
    )
    error_message = "The outputs must identify the service."
  }

  assert {
    condition = (
      output.task_definition_arn == "arn:aws:ecs:ca-central-1:123456789012:task-definition/orders:7" &&
      aws_ecs_service.this[0].task_definition == output.task_definition_arn
    )
    error_message = "The service must run the revision of the output: without the revision, every plan would show a change."
  }

  assert {
    condition = (
      output.log_group_name == "/ecs/orders" &&
      output.log_group_arn == "arn:aws:logs:ca-central-1:123456789012:log-group:/ecs/orders"
    )
    error_message = "The outputs must identify the log group."
  }

  assert {
    condition     = output.security_group_id == null
    error_message = "The output must be null when the module creates no security group."
  }

  assert {
    condition     = output.image == "public.ecr.aws/docker/library/busybox:1.37"
    error_message = "The output must be the image the container runs."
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

run "rejects_a_cluster_name_in_place_of_its_arn" {
  command = plan

  variables {
    cluster_arn = "main"
  }

  expect_failures = [var.cluster_arn]
}

run "rejects_a_service_without_subnets" {
  command = plan

  variables {
    subnet_ids = []
  }

  expect_failures = [var.subnet_ids]
}

run "rejects_an_execution_role_name_in_place_of_its_arn" {
  command = plan

  variables {
    execution_role_arn = "orders-execution"
  }

  expect_failures = [var.execution_role_arn]
}

run "rejects_a_task_role_name_in_place_of_its_arn" {
  command = plan

  variables {
    task_role_arn = "orders-task"
  }

  expect_failures = [var.task_role_arn]
}

run "rejects_a_cpu_fargate_does_not_offer" {
  command = plan

  variables {
    cpu = 300
  }

  expect_failures = [var.cpu]
}

run "rejects_a_memory_fargate_does_not_offer_for_the_cpu" {
  command = plan

  variables {
    cpu    = 512
    memory = 512
  }

  expect_failures = [var.memory]
}

run "rejects_an_unknown_architecture" {
  command = plan

  variables {
    cpu_architecture = "arm64"
  }

  expect_failures = [var.cpu_architecture]
}

run "rejects_a_negative_number_of_tasks" {
  command = plan

  variables {
    desired_count = -1
  }

  expect_failures = [var.desired_count]
}

run "rejects_a_fraction_of_tasks" {
  command = plan

  variables {
    desired_count = 1.5
  }

  expect_failures = [var.desired_count]
}

run "rejects_an_empty_strategy" {
  command = plan

  variables {
    capacity_provider_strategy = []
  }

  expect_failures = [var.capacity_provider_strategy]
}

run "rejects_a_capacity_provider_that_is_not_from_fargate" {
  command = plan

  variables {
    capacity_provider_strategy = [{ capacity_provider = "orders-ec2" }]
  }

  expect_failures = [var.capacity_provider_strategy]
}

run "rejects_a_strategy_that_repeats_a_capacity_provider" {
  command = plan

  variables {
    capacity_provider_strategy = [
      { capacity_provider = "FARGATE", weight = 1 },
      { capacity_provider = "FARGATE", weight = 2 },
    ]
  }

  expect_failures = [var.capacity_provider_strategy]
}

run "rejects_a_base_above_100000" {
  command = plan

  variables {
    capacity_provider_strategy = [{ capacity_provider = "FARGATE", base = 100001 }]
  }

  expect_failures = [var.capacity_provider_strategy]
}

run "rejects_a_negative_base" {
  command = plan

  variables {
    capacity_provider_strategy = [{ capacity_provider = "FARGATE", base = -1 }]
  }

  expect_failures = [var.capacity_provider_strategy]
}

run "rejects_a_weight_above_1000" {
  command = plan

  variables {
    capacity_provider_strategy = [{ capacity_provider = "FARGATE", weight = 1001 }]
  }

  expect_failures = [var.capacity_provider_strategy]
}

run "rejects_a_negative_weight" {
  command = plan

  variables {
    capacity_provider_strategy = [{ capacity_provider = "FARGATE", weight = -1 }, { capacity_provider = "FARGATE_SPOT", weight = 1 }]
  }

  expect_failures = [var.capacity_provider_strategy]
}

run "rejects_a_strategy_with_two_bases" {
  command = plan

  variables {
    capacity_provider_strategy = [
      { capacity_provider = "FARGATE", base = 1 },
      { capacity_provider = "FARGATE_SPOT", base = 1 },
    ]
  }

  expect_failures = [var.capacity_provider_strategy]
}

run "rejects_a_retention_cloudwatch_does_not_offer" {
  command = plan

  variables {
    log_retention_in_days = 45
  }

  expect_failures = [var.log_retention_in_days]
}

run "rejects_an_alias_of_the_key_of_the_logs" {
  command = plan

  variables {
    log_kms_key_arn = "alias/orders"
  }

  expect_failures = [var.log_kms_key_arn]
}
