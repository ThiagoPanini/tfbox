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

run "replaces_the_command_of_the_image" {
  command = plan

  variables {
    command = ["python", "-m", "orders.worker"]
  }

  assert {
    condition     = jsondecode(aws_ecs_task_definition.this.container_definitions)[0].command == ["python", "-m", "orders.worker"]
    error_message = "The container must run the given command, in the order of its arguments."
  }
}

run "gives_the_container_its_environment_variables" {
  command = plan

  variables {
    environment_variables = { STAGE = "production", LOG_LEVEL = "info" }
  }

  assert {
    condition = jsondecode(aws_ecs_task_definition.this.container_definitions)[0].environment == [
      { name = "LOG_LEVEL", value = "info" },
      { name = "STAGE", value = "production" },
    ]
    error_message = "Each variable must reach the container with its own value, in the order of the names."
  }
}

run "gives_the_container_its_secrets_by_reference" {
  command = plan

  variables {
    secrets = {
      DATABASE_URL = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-AbCdEf:url::"
      API_TOKEN    = "arn:aws:ssm:ca-central-1:123456789012:parameter/orders/api-token"
    }
  }

  assert {
    condition = jsondecode(aws_ecs_task_definition.this.container_definitions)[0].secrets == [
      { name = "API_TOKEN", valueFrom = "arn:aws:ssm:ca-central-1:123456789012:parameter/orders/api-token" },
      { name = "DATABASE_URL", valueFrom = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-AbCdEf:url::" },
    ]
    error_message = "Each secret must reach the container as a reference, to a secret or to a parameter, in the order of the names."
  }
}

run "checks_the_health_of_the_container_with_the_defaults_of_ecs" {
  command = plan

  variables {
    health_check = { command = ["CMD-SHELL", "test -f /tmp/ready"] }
  }

  assert {
    condition = jsondecode(aws_ecs_task_definition.this.container_definitions)[0].healthCheck == {
      command  = ["CMD-SHELL", "test -f /tmp/ready"]
      interval = 30
      timeout  = 5
      retries  = 3
    }
    error_message = "Only the command must be needed, and no key may be sent for the start period, which is not the same as zero."
  }
}

run "accepts_the_longest_times_ecs_allows" {
  command = plan

  variables {
    health_check = {
      command      = ["CMD", "/healthy"]
      interval     = 300
      timeout      = 60
      retries      = 10
      start_period = 300
    }
  }

  assert {
    condition = jsondecode(aws_ecs_task_definition.this.container_definitions)[0].healthCheck == {
      command     = ["CMD", "/healthy"]
      interval    = 300
      timeout     = 60
      retries     = 10
      startPeriod = 300
    }
    error_message = "The health check must accept the highest value of each setting."
  }
}

run "publishes_the_port_with_a_name" {
  command = plan

  variables {
    port = 8080
  }

  assert {
    condition = jsondecode(aws_ecs_task_definition.this.container_definitions)[0].portMappings == [
      { name = "main", containerPort = 8080 },
    ]
    error_message = "The container must publish the port, with a name that Service Connect can refer to."
  }
}

run "gives_the_container_more_time_to_end" {
  command = plan

  variables {
    stop_timeout = 120
  }

  assert {
    condition     = jsondecode(aws_ecs_task_definition.this.container_definitions)[0].stopTimeout == 120
    error_message = "The container must have the longest time Fargate allows."
  }
}

run "mounts_the_writable_paths_always_in_the_same_order" {
  command = plan

  variables {
    writable_paths = { "/var/run" = 16, "/tmp" = 128 }
  }

  assert {
    condition = jsondecode(aws_ecs_task_definition.this.container_definitions)[0].linuxParameters == {
      tmpfs = [
        { containerPath = "/tmp", size = 128 },
        { containerPath = "/var/run", size = 16 },
      ]
    }
    error_message = "Each path must be a mount in memory, in the order of the paths and not of the call."
  }
}

run "leaves_the_whole_disk_read_only_on_request" {
  command = plan

  variables {
    writable_paths = {}
  }

  assert {
    condition = (
      jsondecode(aws_ecs_task_definition.this.container_definitions)[0].readonlyRootFilesystem == true &&
      !can(jsondecode(aws_ecs_task_definition.this.container_definitions)[0].linuxParameters)
    )
    error_message = "No path must be writable, and no empty key may be sent in its place."
  }
}

run "makes_the_whole_disk_writable_only_on_request" {
  command = plan

  variables {
    readonly_root_filesystem = false
  }

  assert {
    condition = (
      jsondecode(aws_ecs_task_definition.this.container_definitions)[0].readonlyRootFilesystem == false &&
      !can(jsondecode(aws_ecs_task_definition.this.container_definitions)[0].linuxParameters)
    )
    error_message = "The disk must be writable, sent as such, and nothing may be mounted over it."
  }
}

run "opens_the_container_to_ecs_exec_with_an_init_process" {
  command = plan

  variables {
    enable_execute_command   = true
    readonly_root_filesystem = false
    task_role_arn            = "arn:aws:iam::123456789012:role/orders-task"
  }

  assert {
    condition     = aws_ecs_service.this[0].enable_execute_command
    error_message = "The service must accept ECS Exec."
  }

  assert {
    condition     = jsondecode(aws_ecs_task_definition.this.container_definitions)[0].linuxParameters == { initProcessEnabled = true }
    error_message = "An init process must remove what each session leaves behind, and nothing may be mounted over the disk."
  }
}

run "rejects_an_empty_environment_variable" {
  command = plan

  variables {
    environment_variables = { LOG_LEVEL = "info", STAGE = "" }
  }

  expect_failures = [var.environment_variables]
}

run "rejects_a_null_environment_variable" {
  command = plan

  variables {
    environment_variables = { LOG_LEVEL = "info", STAGE = null }
  }

  expect_failures = [var.environment_variables]
}

run "rejects_a_name_that_is_both_a_variable_and_a_secret" {
  command = plan

  variables {
    environment_variables = { API_TOKEN = "none" }
    secrets               = { API_TOKEN = "arn:aws:ssm:ca-central-1:123456789012:parameter/orders/api-token" }
  }

  expect_failures = [var.environment_variables]
}

run "rejects_a_secret_that_is_not_an_arn" {
  command = plan

  variables {
    secrets = { API_TOKEN = "/orders/api-token" }
  }

  expect_failures = [var.secrets]
}

run "rejects_a_health_check_without_the_kind_of_command" {
  command = plan

  variables {
    health_check = { command = ["/healthy"] }
  }

  expect_failures = [var.health_check]
}

run "rejects_a_health_check_without_a_command" {
  command = plan

  variables {
    health_check = { command = ["CMD"] }
  }

  expect_failures = [var.health_check]
}

run "rejects_a_health_check_with_an_unknown_kind_of_command" {
  command = plan

  variables {
    health_check = { command = ["SHELL", "/healthy"] }
  }

  expect_failures = [var.health_check]
}

run "rejects_a_health_check_every_301_seconds" {
  command = plan

  variables {
    health_check = { command = ["CMD", "/healthy"], interval = 301 }
  }

  expect_failures = [var.health_check]
}

run "rejects_a_health_check_every_4_seconds" {
  command = plan

  variables {
    health_check = { command = ["CMD", "/healthy"], interval = 4, timeout = 2 }
  }

  expect_failures = [var.health_check]
}

run "rejects_a_health_check_that_times_out_after_61_seconds" {
  command = plan

  variables {
    health_check = { command = ["CMD", "/healthy"], timeout = 61 }
  }

  expect_failures = [var.health_check]
}

run "rejects_a_health_check_that_times_out_after_1_second" {
  command = plan

  variables {
    health_check = { command = ["CMD", "/healthy"], timeout = 1 }
  }

  expect_failures = [var.health_check]
}

run "rejects_a_health_check_with_11_retries" {
  command = plan

  variables {
    health_check = { command = ["CMD", "/healthy"], retries = 11 }
  }

  expect_failures = [var.health_check]
}

run "rejects_a_health_check_without_retries" {
  command = plan

  variables {
    health_check = { command = ["CMD", "/healthy"], retries = 0 }
  }

  expect_failures = [var.health_check]
}

# AWS accepts zero, but the provider does not take it for absent, and would recreate the task definition.
run "rejects_a_start_period_of_zero" {
  command = plan

  variables {
    health_check = { command = ["CMD", "/healthy"], start_period = 0 }
  }

  expect_failures = [var.health_check]
}

run "rejects_a_start_period_of_301_seconds" {
  command = plan

  variables {
    health_check = { command = ["CMD", "/healthy"], start_period = 301 }
  }

  expect_failures = [var.health_check]
}

run "rejects_port_0" {
  command = plan

  variables {
    port = 0
  }

  expect_failures = [var.port]
}

run "rejects_a_fraction_of_a_port" {
  command = plan

  variables {
    port = 80.5
  }

  expect_failures = [var.port]
}

run "rejects_a_port_above_65535" {
  command = plan

  variables {
    port = 65536
  }

  expect_failures = [var.port]
}

run "rejects_a_stop_timeout_of_1_second" {
  command = plan

  variables {
    stop_timeout = 1
  }

  expect_failures = [var.stop_timeout]
}

run "rejects_a_stop_timeout_above_120" {
  command = plan

  variables {
    stop_timeout = 121
  }

  expect_failures = [var.stop_timeout]
}

run "rejects_a_writable_path_that_is_not_absolute" {
  command = plan

  variables {
    writable_paths = { "tmp" = 64 }
  }

  expect_failures = [var.writable_paths]
}

run "rejects_a_writable_path_without_size" {
  command = plan

  variables {
    writable_paths = { "/tmp" = 0 }
  }

  expect_failures = [var.writable_paths]
}

run "rejects_a_writable_path_with_a_fraction_of_a_mib" {
  command = plan

  variables {
    writable_paths = { "/tmp" = 1.5 }
  }

  expect_failures = [var.writable_paths]
}

run "rejects_writable_paths_as_large_as_the_memory" {
  command = plan

  variables {
    writable_paths = { "/tmp" = 256, "/var/run" = 256 }
  }

  expect_failures = [var.writable_paths]
}

run "rejects_ecs_exec_on_a_read_only_disk" {
  command = plan

  variables {
    enable_execute_command = true
    task_role_arn          = "arn:aws:iam::123456789012:role/orders-task"
  }

  expect_failures = [var.enable_execute_command]
}

run "rejects_ecs_exec_without_a_task_role" {
  command = plan

  variables {
    enable_execute_command   = true
    readonly_root_filesystem = false
  }

  expect_failures = [var.enable_execute_command]
}
