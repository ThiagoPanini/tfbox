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

  # Not a variable of the module: the runs of a service behind a Network Load Balancer share it.
  network_listener = {
    load_balancer_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/net/main/50dc6c495c0c9188"
    port              = 6379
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

run "creates_the_target_group_and_the_rule_of_the_given_listener" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
  }

  override_resource {
    target          = aws_lb_target_group.this
    override_during = plan
    values = {
      arn                = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders-created/73e2d6bc24d8a067"
      preserve_client_ip = "left out"
    }
  }

  assert {
    condition = (
      aws_lb_target_group.this[0].target_type == "ip" &&
      aws_lb_target_group.this[0].protocol == "HTTP" &&
      aws_lb_target_group.this[0].protocol_version == "HTTP1" &&
      aws_lb_target_group.this[0].port == 8080 &&
      aws_lb_target_group.this[0].vpc_id == "vpc-main"
    )
    error_message = "The target group must take the IP addresses of the tasks, in the given VPC, and speak HTTP to the container by default."
  }

  assert {
    condition     = aws_lb_target_group.this[0].preserve_client_ip == "left out" && length(aws_lb_listener.this) == 0
    error_message = "What only a Network Load Balancer has must not reach an Application one."
  }

  assert {
    condition = (
      aws_lb_listener_rule.this[0].listener_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2" &&
      one(aws_lb_listener_rule.this[0].action).type == "forward" &&
      one(aws_lb_listener_rule.this[0].action).target_group_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders-created/73e2d6bc24d8a067"
    )
    error_message = "The rule must be in the given listener and send the traffic to the target group."
  }

  assert {
    condition = (
      one(aws_ecs_service.this[0].load_balancer).target_group_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders-created/73e2d6bc24d8a067" &&
      one(aws_ecs_service.this[0].load_balancer).container_name == "orders" &&
      one(aws_ecs_service.this[0].load_balancer).container_port == 8080 &&
      aws_ecs_service.this[0].health_check_grace_period_seconds == 60
    )
    error_message = "The tasks must be registered in the target group that the module creates."
  }

  assert {
    condition     = length(aws_lb_listener_certificate.this) == 0
    error_message = "The listener must keep only its own certificates when the service brings none."
  }
}

# Written out, because another way of computing the four characters would replace the target group of
# every service, which stops answering for some minutes. The next runs compare their name with this one.
run "names_the_target_group_after_the_service_and_what_aws_never_changes_in_it" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
  }

  assert {
    condition     = aws_lb_target_group.this[0].name == "orders-6641"
    error_message = "The name must be the one of the service and four characters, the same in every version of the module."
  }
}

run "accepts_the_longest_name_that_a_target_group_has_room_for" {
  command = plan

  variables {
    name          = "orders-of-the-north-region1"
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
  }

  assert {
    condition     = aws_lb_target_group.this[0].name == "orders-of-the-north-region1-6641" && length(aws_lb_target_group.this[0].name) == 32
    error_message = "A service name of 27 characters must fit, with the four of the module, in the 32 that AWS accepts."
  }
}

run "keeps_the_target_group_when_the_port_changes" {
  command = plan

  variables {
    port          = 9090
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
  }

  assert {
    condition     = aws_lb_target_group.this[0].name == "orders-6641"
    error_message = "The name must not depend on the port, or a change of port would replace the target group."
  }

  assert {
    condition     = one(aws_ecs_service.this[0].load_balancer).container_port == 9090
    error_message = "The service must register its tasks with the new port."
  }
}

# Out of the real apply by exclusion: a target group has a single protocol, and the services of `complete`
# that have a rule use HTTP.
run "speaks_https_to_the_container_in_another_target_group" {
  command = plan

  variables {
    port          = 8443
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", protocol = "HTTPS" }
  }

  assert {
    condition     = aws_lb_target_group.this[0].protocol == "HTTPS" && aws_lb_target_group.this[0].protocol_version == "HTTP1"
    error_message = "The load balancer must speak HTTPS to the container."
  }

  assert {
    condition     = aws_lb_target_group.this[0].name == "orders-be37"
    error_message = "Another protocol must give another name, because AWS refuses a second target group with the same one."
  }
}

run "speaks_grpc_to_the_container_in_another_target_group" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", protocol_version = "GRPC" }
  }

  assert {
    condition     = aws_lb_target_group.this[0].protocol == "HTTP" && aws_lb_target_group.this[0].protocol_version == "GRPC"
    error_message = "The load balancer must speak gRPC to the container."
  }

  assert {
    condition = one([
      for item in aws_lb_target_group.this[0].health_check : "${item.protocol} ${item.path} answers ${item.matcher}"
    ]) == "HTTP /AWS.ALB/healthcheck answers 12"
    error_message = "The health check must be the one AWS does over gRPC, where 12 is a method that the application does not have."
  }

  assert {
    condition     = aws_lb_target_group.this[0].name == "orders-8dfc"
    error_message = "Another version must give another name, because AWS refuses a second target group with the same one."
  }
}

# Out of the real apply by exclusion: a target group has a single version, and the services of `complete`
# that have a rule use HTTP/1.1 and gRPC.
run "speaks_http2_to_the_container_in_another_target_group" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", protocol_version = "HTTP2" }
  }

  assert {
    condition     = aws_lb_target_group.this[0].protocol == "HTTP" && aws_lb_target_group.this[0].protocol_version == "HTTP2"
    error_message = "The load balancer must speak HTTP/2 to the container."
  }

  assert {
    condition = one([
      for item in aws_lb_target_group.this[0].health_check : "${item.protocol} ${item.path} answers ${item.matcher}"
    ]) == "HTTP / answers 200"
    error_message = "The health check must be the one of HTTP, and not the one of gRPC."
  }

  assert {
    condition     = aws_lb_target_group.this[0].name == "orders-ec6b"
    error_message = "Another version must give another name, because AWS refuses a second target group with the same one."
  }
}

run "puts_the_target_group_in_the_vpc_of_the_created_security_group" {
  command = plan

  variables {
    port           = 8080
    security_group = { vpc_id = "vpc-other", egress_rules = {} }
    load_balancer  = { rule = var.listener_rule }
  }

  assert {
    condition     = aws_lb_target_group.this[0].vpc_id == "vpc-other"
    error_message = "The VPC must only be needed once."
  }

  assert {
    condition     = aws_lb_target_group.this[0].name == "orders-9537"
    error_message = "Another VPC must give another name, because AWS refuses a second target group with the same one."
  }
}

run "checks_the_health_of_the_tasks_over_http_by_default" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
  }

  assert {
    condition = one([
      for item in aws_lb_target_group.this[0].health_check :
      "${item.protocol} ${item.path} answers ${item.matcher}, every ${item.interval}s, in ${item.timeout}s, ${item.healthy_threshold} up, ${item.unhealthy_threshold} down"
    ]) == "HTTP / answers 200, every 10s, in 5s, 2 up, 3 down"
    error_message = "Only the root must be needed, and a task that fails must leave the load balancer in 30 seconds."
  }

  assert {
    condition     = aws_lb_target_group.this[0].deregistration_delay == "30"
    error_message = "A deployment must wait 30 seconds, and not the 5 minutes of AWS, for each old task."
  }
}

run "checks_the_health_of_the_tasks_as_it_is_told" {
  command = plan

  variables {
    port = 8443
    load_balancer = {
      rule                 = var.listener_rule
      vpc_id               = "vpc-main"
      protocol             = "HTTPS"
      deregistration_delay = 0

      health_check = {
        path                = "/health"
        matcher             = "200-204,301"
        interval            = 300
        timeout             = 120
        healthy_threshold   = 10
        unhealthy_threshold = 10
      }
    }
  }

  assert {
    condition = one([
      for item in aws_lb_target_group.this[0].health_check :
      "${item.protocol} ${item.path} answers ${item.matcher}, every ${item.interval}s, in ${item.timeout}s, ${item.healthy_threshold} up, ${item.unhealthy_threshold} down"
    ]) == "HTTPS /health answers 200-204,301, every 300s, in 120s, 10 up, 10 down"
    error_message = "The health check must have the given settings, up to the highest values of AWS, and use the protocol of the container."
  }

  assert {
    condition     = aws_lb_target_group.this[0].deregistration_delay == "0"
    error_message = "Zero must mean no wait, and not the default."
  }
}

# An override only fills in what the module does not send, so it stands for the choice of the provider.
run "routes_by_host_and_leaves_the_priority_to_the_provider_by_default" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
  }

  override_resource {
    target          = aws_lb_listener_rule.this
    override_during = plan
    values          = { priority = 7 }
  }

  assert {
    condition = (
      one(one(aws_lb_listener_rule.this[0].condition).host_header).values == toset(["orders.example.com"]) &&
      length(one(aws_lb_listener_rule.this[0].condition).path_pattern) == 0
    )
    error_message = "The rule must only ask for the given host."
  }

  assert {
    condition     = aws_lb_listener_rule.this[0].priority == 7
    error_message = "The module must send no priority, which could be the one of another service."
  }
}

run "routes_by_path_alone" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      vpc_id = "vpc-main"
      rule   = { listener_arn = var.listener_rule.listener_arn, paths = ["/orders", "/orders/*"] }
    }
  }

  assert {
    condition = (
      one(one(aws_lb_listener_rule.this[0].condition).path_pattern).values == toset(["/orders", "/orders/*"]) &&
      length(one(aws_lb_listener_rule.this[0].condition).host_header) == 0
    )
    error_message = "The rule must only ask for the given paths."
  }
}

run "routes_by_host_and_path_in_the_given_priority" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      vpc_id = "vpc-main"
      rule = {
        listener_arn = var.listener_rule.listener_arn
        hosts        = ["orders.example.com", "*.orders.example.com"]
        paths        = ["/api/*"]
        priority     = 50000
      }
    }
  }

  assert {
    condition = jsonencode(sort(flatten([
      for item in aws_lb_listener_rule.this[0].condition : concat(
        [for host in item.host_header : [for value in host.values : "host ${value}"]],
        [for path in item.path_pattern : [for value in path.values : "path ${value}"]],
      )
    ]))) == jsonencode(["host *.orders.example.com", "host orders.example.com", "path /api/*"])
    error_message = "The rule must ask for any of the hosts and for the path."
  }

  assert {
    condition     = length(aws_lb_listener_rule.this[0].condition) == 2 && aws_lb_listener_rule.this[0].priority == 50000
    error_message = "The host and the path must be two conditions, which AWS asks for together, in the given priority."
  }
}

run "adds_the_certificate_of_the_service_to_the_listener" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      vpc_id = "vpc-main"
      rule = {
        listener_arn = var.listener_rule.listener_arn
        hosts        = ["orders.example.com"]
        certificate  = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-2222-3333-4444-555555555555" }
      }
    }
  }

  assert {
    condition = (
      aws_lb_listener_certificate.this[0].listener_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2" &&
      aws_lb_listener_certificate.this[0].certificate_arn == "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-2222-3333-4444-555555555555"
    )
    error_message = "The certificate must go to the listener of the rule, next to the ones it already has."
  }
}

run "accepts_a_server_certificate_from_iam" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      vpc_id = "vpc-main"
      rule = {
        listener_arn = var.listener_rule.listener_arn
        hosts        = ["orders.example.com"]
        certificate  = { arn = "arn:aws:iam::123456789012:server-certificate/orders" }
      }
    }
  }

  assert {
    condition     = aws_lb_listener_certificate.this[0].certificate_arn == "arn:aws:iam::123456789012:server-certificate/orders"
    error_message = "The listener must receive the certificate from IAM as it receives the one from ACM."
  }
}

# Compared as JSON, where a null has no type.
run "opens_the_way_from_the_load_balancer_to_the_port_of_the_container" {
  command = plan

  variables {
    port = 8080
    security_group = {
      vpc_id        = "vpc-main"
      egress_rules  = { vpc = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "10.0.0.0/16" } }
      ingress_rules = { metrics = { ip_protocol = "tcp", from_port = 9100, to_port = 9100, cidr_ipv4 = "10.0.0.0/16" } }
    }
    load_balancer = { rule = var.listener_rule, security_group = { id = "sg-load-balancer" } }
  }

  override_resource {
    target          = aws_security_group.this
    override_during = plan
    values          = { id = "sg-created" }
  }

  assert {
    condition = jsonencode([
      for rule in aws_vpc_security_group_ingress_rule.load_balancer : [
        rule.security_group_id, rule.description, rule.ip_protocol, rule.from_port, rule.to_port,
        rule.cidr_ipv4, rule.cidr_ipv6, rule.prefix_list_id, rule.referenced_security_group_id,
      ]
    ]) == jsonencode([["sg-created", "From the load balancer", "tcp", 8080, 8080, null, null, null, "sg-load-balancer"]])
    error_message = "The group of the service must let the load balancer in, on the port of the container and on no other."
  }

  assert {
    condition = jsonencode([
      for rule in aws_vpc_security_group_egress_rule.load_balancer : [
        rule.security_group_id, rule.description, rule.ip_protocol, rule.from_port, rule.to_port,
        rule.cidr_ipv4, rule.cidr_ipv6, rule.prefix_list_id, rule.referenced_security_group_id,
      ]
    ]) == jsonencode([["sg-load-balancer", "To the ECS service orders", "tcp", 8080, 8080, null, null, null, "sg-created"]])
    error_message = "The group of the load balancer must let it out to the service, on the port of the container and on no other."
  }

  # A rule changed in place would cut the tasks of the previous port off before the new ones start.
  assert {
    condition     = keys(aws_vpc_security_group_ingress_rule.load_balancer) == ["8080"] && keys(aws_vpc_security_group_egress_rule.load_balancer) == ["8080"]
    error_message = "Each port must have rules of its own, so that both ports are open during the deployment that changes it."
  }

  assert {
    condition     = keys(aws_vpc_security_group_egress_rule.this) == ["vpc"] && keys(aws_vpc_security_group_ingress_rule.this) == ["metrics"]
    error_message = "The rules given by the caller must stay as they are."
  }
}

run "leaves_the_rules_to_the_caller_without_the_group_of_the_load_balancer" {
  command = plan

  variables {
    port           = 8080
    security_group = { vpc_id = "vpc-main", egress_rules = {} }
    load_balancer  = { rule = var.listener_rule }
  }

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.load_balancer) == 0 && length(aws_vpc_security_group_egress_rule.load_balancer) == 0
    error_message = "The module must write no rule on its own when it does not know the group of the load balancer."
  }
}

run "creates_the_target_group_and_a_tcp_listener_in_the_given_load_balancer" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main" }
  }

  override_resource {
    target          = aws_lb_target_group.this
    override_during = plan
    values = {
      arn              = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders-created/73e2d6bc24d8a067"
      protocol_version = "left out"
    }
  }

  override_resource {
    target          = aws_lb_listener.this
    override_during = plan
    values          = { ssl_policy = "left out" }
  }

  assert {
    condition = (
      aws_lb_target_group.this[0].target_type == "ip" &&
      aws_lb_target_group.this[0].protocol == "TCP" &&
      aws_lb_target_group.this[0].protocol_version == "left out" &&
      aws_lb_target_group.this[0].port == 8080 &&
      aws_lb_target_group.this[0].vpc_id == "vpc-main"
    )
    error_message = "The target group must take the IP addresses of the tasks, in the given VPC, and speak TCP to the container."
  }

  assert {
    condition = (
      aws_lb_listener.this[0].load_balancer_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/net/main/50dc6c495c0c9188" &&
      aws_lb_listener.this[0].port == 6379 &&
      aws_lb_listener.this[0].protocol == "TCP" &&
      one(aws_lb_listener.this[0].default_action).type == "forward" &&
      one(aws_lb_listener.this[0].default_action).target_group_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders-created/73e2d6bc24d8a067"
    )
    error_message = "The listener must be in the given load balancer and port, and send every connection to the target group."
  }

  assert {
    condition     = aws_lb_listener.this[0].certificate_arn == null && aws_lb_listener.this[0].ssl_policy == "left out"
    error_message = "AWS refuses a certificate and a security policy in a TCP listener."
  }

  assert {
    condition     = aws_lb_target_group.this[0].preserve_client_ip == "false"
    error_message = "The container must see the address of the load balancer, or the service could not call itself through it."
  }

  assert {
    condition     = length(aws_lb_listener_rule.this) == 0
    error_message = "Only an Application Load Balancer takes a rule."
  }

  assert {
    condition = (
      one(aws_ecs_service.this[0].load_balancer).target_group_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders-created/73e2d6bc24d8a067" &&
      one(aws_ecs_service.this[0].load_balancer).container_name == "orders" &&
      one(aws_ecs_service.this[0].load_balancer).container_port == 8080 &&
      aws_ecs_service.this[0].health_check_grace_period_seconds == 60
    )
    error_message = "The tasks must be registered in the target group that the module creates."
  }
}

run "checks_whether_the_port_opens_behind_a_network_load_balancer_by_default" {
  command = plan

  variables {
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main" }
  }

  # A path and a matcher that are null would keep the value of an earlier HTTP check, which the
  # provider refuses in a TCP one.
  assert {
    condition = one([
      for item in aws_lb_target_group.this[0].health_check :
      "${item.protocol} '${item.path}' answers '${item.matcher}', every ${item.interval}s, in ${item.timeout}s, ${item.healthy_threshold} up, ${item.unhealthy_threshold} down"
    ]) == "TCP '' answers '', every 10s, in 5s, 2 up, 3 down"
    error_message = "A container that does not speak HTTP must pass, and the path and the matcher must be empty."
  }

  assert {
    condition     = aws_lb_target_group.this[0].deregistration_delay == "120"
    error_message = "A deployment must give the connections of an old task 2 minutes to end."
  }
}

run "checks_the_health_of_the_tasks_over_http_behind_a_network_load_balancer_on_request" {
  command = plan

  variables {
    port = 6379
    load_balancer = {
      listener             = var.network_listener
      vpc_id               = "vpc-main"
      deregistration_delay = 0
      health_check         = { path = "/health" }
    }
  }

  assert {
    condition = one([
      for item in aws_lb_target_group.this[0].health_check :
      "${item.protocol} ${item.path} answers ${item.matcher}, every ${item.interval}s, in ${item.timeout}s, ${item.healthy_threshold} up, ${item.unhealthy_threshold} down"
    ]) == "HTTP /health answers 200, every 10s, in 5s, 2 up, 3 down"
    error_message = "A path must be enough to check the health over HTTP, and must not change the times."
  }

  assert {
    condition     = aws_lb_target_group.this[0].protocol == "TCP" && aws_lb_target_group.this[0].deregistration_delay == "0"
    error_message = "The traffic must still be TCP, and zero must mean no wait."
  }
}

run "accepts_any_answer_over_http_behind_a_network_load_balancer" {
  command = plan

  variables {
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main", health_check = { path = "/", matcher = "200-599" } }
  }

  assert {
    condition     = one(aws_lb_target_group.this[0].health_check).matcher == "200-599"
    error_message = "A Network Load Balancer accepts codes up to 599, and an Application one only up to 499."
  }
}

# Written out for the same reason as in the runs of a listener rule.
run "names_the_target_group_of_a_network_load_balancer_the_same_way" {
  command = plan

  variables {
    name          = "orders-of-the-north-region1"
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main" }
  }

  assert {
    condition     = aws_lb_target_group.this[0].name == "orders-of-the-north-region1-fddb" && length(aws_lb_target_group.this[0].name) == 32
    error_message = "The name must be the one of the service and four characters, and another protocol must give another name."
  }
}

# Trivy does not examine a listener in a load balancer that comes from outside the module, so this is
# what checks the policy.
run "decrypts_tls_in_the_load_balancer_with_the_recommended_policy_by_default" {
  command = plan

  variables {
    port = 6379
    load_balancer = {
      vpc_id = "vpc-main"
      listener = {
        load_balancer_arn = var.network_listener.load_balancer_arn
        port              = 6380
        protocol          = "TLS"
        certificate_arn   = "arn:aws:acm:ca-central-1:123456789012:certificate/12345678-1234-1234-1234-123456789012"
      }
    }
  }

  assert {
    condition = (
      aws_lb_listener.this[0].port == 6380 &&
      aws_lb_listener.this[0].protocol == "TLS" &&
      aws_lb_listener.this[0].certificate_arn == "arn:aws:acm:ca-central-1:123456789012:certificate/12345678-1234-1234-1234-123456789012" &&
      aws_lb_listener.this[0].ssl_policy == "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
    )
    error_message = "The listener must use the given certificate and the policy that AWS recommends, and not the one of 2016 that a listener gets without one."
  }

  assert {
    condition     = aws_lb_target_group.this[0].protocol == "TCP"
    error_message = "The container must receive what the load balancer has already decrypted."
  }
}

run "decrypts_tls_with_the_given_policy" {
  command = plan

  variables {
    port = 6379
    load_balancer = {
      vpc_id = "vpc-main"
      listener = {
        load_balancer_arn = var.network_listener.load_balancer_arn
        port              = 6380
        protocol          = "TLS"
        certificate_arn   = "arn:aws:iam::123456789012:server-certificate/orders"
        ssl_policy        = "ELBSecurityPolicy-TLS13-1-3-PQ-2025-09"
      }
    }
  }

  assert {
    condition     = aws_lb_listener.this[0].ssl_policy == "ELBSecurityPolicy-TLS13-1-3-PQ-2025-09"
    error_message = "The listener must use the given policy."
  }
}

run "shows_the_address_of_the_client_to_the_container_only_on_request" {
  command = plan

  variables {
    port = 6379
    load_balancer = {
      vpc_id = "vpc-main"
      listener = {
        load_balancer_arn  = var.network_listener.load_balancer_arn
        port               = 6379
        preserve_client_ip = true
      }
    }
  }

  assert {
    condition     = aws_lb_target_group.this[0].preserve_client_ip == "true"
    error_message = "The container must see the address of the client."
  }
}

run "opens_the_way_from_a_network_load_balancer_to_the_port_of_the_container" {
  command = plan

  variables {
    port           = 8080
    security_group = { vpc_id = "vpc-main", egress_rules = {} }
    load_balancer  = { listener = var.network_listener, security_group = { id = "sg-load-balancer" } }
  }

  override_resource {
    target          = aws_security_group.this
    override_during = plan
    values          = { id = "sg-created" }
  }

  assert {
    condition = jsonencode([
      for rule in [
        aws_vpc_security_group_ingress_rule.load_balancer["8080"],
        aws_vpc_security_group_egress_rule.load_balancer["8080"],
      ] : [rule.security_group_id, rule.ip_protocol, rule.from_port, rule.to_port, rule.referenced_security_group_id]
    ]) == jsonencode([["sg-created", "tcp", 8080, 8080, "sg-load-balancer"], ["sg-load-balancer", "tcp", 8080, 8080, "sg-created"]])
    error_message = "The two groups must let the traffic through on the port of the container, which is not the one of the listener."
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

run "runs_a_ready_image_without_a_repository_or_a_build" {
  command = plan

  assert {
    condition = (
      length(aws_ecr_repository.this) == 0 &&
      length(aws_ecr_lifecycle_policy.this) == 0 &&
      length(terraform_data.image) == 0
    )
    error_message = "A ready image must need neither a repository nor Docker."
  }

  assert {
    condition     = output.repository_url == null && output.repository_arn == null
    error_message = "The outputs of the repository must be null without one."
  }
}

run "creates_a_private_repository_for_the_image_it_builds" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source" }
  }

  assert {
    condition = (
      aws_ecr_repository.this[0].name == "orders" &&
      aws_ecr_repository.this[0].image_tag_mutability == "IMMUTABLE" &&
      one(aws_ecr_repository.this[0].image_scanning_configuration).scan_on_push &&
      one(aws_ecr_repository.this[0].encryption_configuration).encryption_type == "AES256"
    )
    error_message = "The repository must have the name of the service, tags that never change, a scan of each image and encryption."
  }

  assert {
    condition     = aws_ecr_repository.this[0].force_delete
    error_message = "The repository must go away with the service, whatever is in it."
  }

  assert {
    condition = jsondecode(aws_ecr_lifecycle_policy.this[0].policy).rules == [{
      rulePriority = 1
      description  = "Keep the last 10 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 10 }
      action       = { type = "expire" }
    }]
    error_message = "The repository must keep the last 10 images: a rule by age would delete the only one of a stable service."
  }

  assert {
    condition = (
      output.repository_url == "123456789012.dkr.ecr.ca-central-1.amazonaws.com/orders" &&
      output.repository_arn == "arn:aws:ecr:ca-central-1:123456789012:repository/orders"
    )
    error_message = "The outputs must identify the repository."
  }
}

# Written out, because another way of computing it would build and deploy again
# every service that uses build. The next runs compare their tag with this one.
run "tags_the_image_with_the_hash_of_what_it_is_built_from" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source" }
  }

  assert {
    condition     = endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "The tag must be the same in every machine and in every version of the module."
  }
}

run "does_not_build_again_for_the_files_it_excludes" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source-with-leftovers" }
  }

  assert {
    condition     = endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "What editors, git and Python leave in the directory must not be a change."
  }
}

run "counts_only_the_files_the_caller_does_not_exclude" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source-with-leftovers", exclude_patterns = [] }
  }

  assert {
    condition     = !endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "A list given by the caller must replace the default one, and here every file counts."
  }
}

run "builds_again_when_a_file_changes" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source-changed" }
  }

  assert {
    condition     = !endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "The tag must change with the content of a file."
  }
}

run "builds_again_when_it_takes_another_dockerfile" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", dockerfile = "main.py" }
  }

  assert {
    condition     = !endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "The tag must change with the Dockerfile."
  }
}

run "builds_again_when_an_argument_changes" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", args = { VERSION = "2" } }
  }

  assert {
    condition     = !endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "The tag must change with the build arguments."
  }
}

run "builds_again_when_the_architecture_changes" {
  command = plan

  variables {
    image            = null
    build            = { source_dir = "tests/source" }
    cpu_architecture = "ARM64"
  }

  assert {
    condition     = !endswith(terraform_data.image[0].input, ":53eb1fcf8e6f43583c10675f939f287ca634e7d44c865fd5d11fc07599b274ba")
    error_message = "The tag must change with the architecture the image is built for."
  }
}

run "runs_the_image_it_builds" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source" }
  }

  override_resource {
    target          = terraform_data.image
    override_during = plan
    values          = { output = "the image that was sent" }
  }

  assert {
    condition = (
      jsondecode(aws_ecs_task_definition.this.container_definitions)[0].image == "the image that was sent" &&
      output.image == "the image that was sent"
    )
    error_message = "The container must take the output of the build, which only a new build changes, and only after it."
  }
}

run "keeps_every_image_only_on_request" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", keep_images = 0 }
  }

  assert {
    condition     = length(aws_ecr_repository.this) == 1 && length(aws_ecr_lifecycle_policy.this) == 0
    error_message = "No image may ever be deleted from the repository."
  }
}

# Out of the real apply for being a security boundary: the test role cannot create a key.
run "encrypts_the_repository_with_the_given_key" {
  command = plan

  variables {
    image = null
    build = {
      source_dir  = "tests/source"
      kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/0f1e2d3c"
    }
  }

  assert {
    condition = one(aws_ecr_repository.this[0].encryption_configuration) == {
      encryption_type = "KMS"
      kms_key         = "arn:aws:kms:ca-central-1:123456789012:key/0f1e2d3c"
    }
    error_message = "The images must be encrypted with the key."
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

run "leaves_the_number_of_tasks_to_the_scaling_on_request" {
  command = plan

  variables {
    desired_count = 5
    autoscaling   = { min_capacity = 2, max_capacity = 10, cpu_target = 60 }
  }

  assert {
    condition     = length(aws_ecs_service.this) == 0 && length(aws_ecs_service.autoscaled) == 1
    error_message = "Only the service that ignores its number of tasks must exist, or Terraform would undo the scaling."
  }

  assert {
    condition     = aws_ecs_service.autoscaled[0].name == "orders" && aws_ecs_service.autoscaled[0].desired_count == 2
    error_message = "The service must start with the minimum of the scaling, and not with desired_count."
  }
}

run "keeps_the_cpu_and_the_memory_of_the_service_at_their_targets" {
  command = plan

  variables {
    autoscaling = { min_capacity = 0, max_capacity = 10, cpu_target = 60, memory_target = 70 }
  }

  assert {
    condition = (
      aws_appautoscaling_target.this[0].service_namespace == "ecs" &&
      aws_appautoscaling_target.this[0].scalable_dimension == "ecs:service:DesiredCount" &&
      aws_appautoscaling_target.this[0].resource_id == "service/main/orders" &&
      aws_appautoscaling_target.this[0].min_capacity == 0 &&
      aws_appautoscaling_target.this[0].max_capacity == 10
    )
    error_message = "The number of tasks of the service must stay between the minimum and the maximum."
  }

  assert {
    condition = {
      for policy in aws_appautoscaling_policy.utilization :
      policy.name => one([
        for item in policy.target_tracking_scaling_policy_configuration :
        "${one(item.predefined_metric_specification).predefined_metric_type} at ${item.target_value}, ${item.scale_in_cooldown}s in, ${item.scale_out_cooldown}s out"
      ])
      } == {
      orders-cpu    = "ECSServiceAverageCPUUtilization at 60, 300s in, 60s out"
      orders-memory = "ECSServiceAverageMemoryUtilization at 70, 300s in, 60s out"
    }
    error_message = "Each target must be a policy of its own, named after the service, that removes tasks more slowly than it adds them."
  }

  assert {
    condition = alltrue([
      for policy in aws_appautoscaling_policy.utilization :
      policy.policy_type == "TargetTrackingScaling" &&
      policy.service_namespace == "ecs" &&
      policy.scalable_dimension == "ecs:service:DesiredCount" &&
      policy.resource_id == "service/main/orders"
    ])
    error_message = "Every policy must track its target and act on the number of tasks of the service."
  }
}

run "tracks_a_single_target_with_its_own_cooldowns" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2, memory_target = 80, scale_in_cooldown = 900, scale_out_cooldown = 0 }
  }

  assert {
    condition = [
      for policy in aws_appautoscaling_policy.utilization :
      one([for item in policy.target_tracking_scaling_policy_configuration : "${policy.name}, ${item.scale_in_cooldown}s in, ${item.scale_out_cooldown}s out"])
    ] == ["orders-memory, 900s in, 0s out"]
    error_message = "A target left out must have no policy, and the cooldowns must be the given ones."
  }
}

run "keeps_the_requests_of_each_task_at_the_target" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
    autoscaling   = { min_capacity = 1, max_capacity = 10, requests_target = 1000, scale_in_cooldown = 600, scale_out_cooldown = 30 }
  }

  override_resource {
    target          = aws_lb_target_group.this
    override_during = plan
    values = {
      arn        = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders-6641/73e2d6bc24d8a067"
      arn_suffix = "targetgroup/orders-6641/73e2d6bc24d8a067"
    }
  }

  assert {
    condition = (
      aws_appautoscaling_policy.requests[0].name == "orders-requests" &&
      aws_appautoscaling_policy.requests[0].policy_type == "TargetTrackingScaling" &&
      aws_appautoscaling_policy.requests[0].service_namespace == "ecs" &&
      aws_appautoscaling_policy.requests[0].scalable_dimension == "ecs:service:DesiredCount" &&
      aws_appautoscaling_policy.requests[0].resource_id == "service/main/orders"
    )
    error_message = "The policy must be named after the service and act on its number of tasks."
  }

  assert {
    condition = one([
      for item in aws_appautoscaling_policy.requests[0].target_tracking_scaling_policy_configuration :
      "${one(item.predefined_metric_specification).predefined_metric_type} at ${item.target_value}, ${item.scale_in_cooldown}s in, ${item.scale_out_cooldown}s out"
    ]) == "ALBRequestCountPerTarget at 1000, 600s in, 30s out"
    error_message = "The policy must keep the requests of each task at the target, with the given cooldowns."
  }

  assert {
    condition = one([
      for item in aws_appautoscaling_policy.requests[0].target_tracking_scaling_policy_configuration :
      one(item.predefined_metric_specification).resource_label
    ]) == "app/main/50dc6c495c0c9188/targetgroup/orders-6641/73e2d6bc24d8a067"
    error_message = "The metric must be the one of the load balancer of the listener and of the target group of the service."
  }

  assert {
    condition     = length(aws_appautoscaling_policy.utilization) == 0
    error_message = "A target left out must have no policy."
  }
}

run "tracks_the_requests_along_with_the_cpu" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
    autoscaling   = { min_capacity = 1, max_capacity = 10, requests_target = 1000, cpu_target = 60 }
  }

  assert {
    condition = (
      aws_appautoscaling_policy.requests[0].name == "orders-requests" &&
      keys(aws_appautoscaling_policy.utilization) == ["cpu"]
    )
    error_message = "Each target must be a policy of its own."
  }
}

# Out of the real apply for being a security boundary: it takes a minimum of one task, and the tests
# never run a container.
run "keeps_the_messages_waiting_per_task_at_the_target" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 1
      max_capacity = 10
      cpu_target   = 60
      queue        = { name = "jobs", backlog_per_task = 100 }
    }
  }

  assert {
    condition = (
      aws_appautoscaling_policy.queue[0].name == "orders-queue" &&
      aws_appautoscaling_policy.queue[0].policy_type == "TargetTrackingScaling" &&
      aws_appautoscaling_policy.queue[0].service_namespace == "ecs" &&
      aws_appautoscaling_policy.queue[0].scalable_dimension == "ecs:service:DesiredCount" &&
      aws_appautoscaling_policy.queue[0].resource_id == "service/main/orders" &&
      one(aws_appautoscaling_policy.queue[0].target_tracking_scaling_policy_configuration).target_value == 100 &&
      one(aws_appautoscaling_policy.queue[0].target_tracking_scaling_policy_configuration).scale_in_cooldown == 300 &&
      one(aws_appautoscaling_policy.queue[0].target_tracking_scaling_policy_configuration).scale_out_cooldown == 60
    )
    error_message = "The policy must track the given number of messages per task, and be named after the service."
  }

  # The task count of AWS/ECS, because the one of Container Insights only exists in a cluster that turns it on.
  assert {
    condition = {
      for query in one(one(aws_appautoscaling_policy.queue[0].target_tracking_scaling_policy_configuration).customized_metric_specification).metrics :
      query.id => try(
        "${one(one(query.metric_stat).metric).namespace} ${one(one(query.metric_stat).metric).metric_name}, ${one(query.metric_stat).stat}, ${join(" ", sort([for dimension in one(one(query.metric_stat).metric).dimensions : "${dimension.name}=${dimension.value}"]))}",
        query.expression
      )
      } == {
      visible = "AWS/SQS ApproximateNumberOfMessagesVisible, Sum, QueueName=jobs"
      tasks   = "AWS/ECS LiveTaskCount, Average, ClusterName=main ServiceName=orders"
      backlog = "visible / tasks"
    }
    error_message = "The metric must be the messages that wait in the queue divided by the tasks of this service."
  }

  assert {
    condition = {
      for query in one(one(aws_appautoscaling_policy.queue[0].target_tracking_scaling_policy_configuration).customized_metric_specification).metrics :
      query.id => query.return_data
    } == { visible = false, tasks = false, backlog = true }
    error_message = "The policy must track the division, and nothing else."
  }

  assert {
    condition = (
      keys(aws_appautoscaling_policy.utilization) == ["cpu"] &&
      length(aws_appautoscaling_policy.queue_steps) == 0 &&
      length(aws_cloudwatch_metric_alarm.queue_out) == 0 &&
      length(aws_cloudwatch_metric_alarm.queue_in) == 0
    )
    error_message = "It must work along with the CPU target, and without the alarms of the steps."
  }
}

run "adds_tasks_in_steps_as_the_queue_grows" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 10

      queue_steps = {
        name = "jobs"
        scale_out = [
          { messages = 1, add = 1 },
          { messages = 100, add = 3 },
          { messages = 500, add = 5 },
        ]
      }
    }
  }

  override_resource {
    target          = aws_appautoscaling_policy.queue_steps["out"]
    override_during = plan
    values          = { arn = "arn:aws:autoscaling:ca-central-1:123456789012:scalingPolicy:out" }
  }

  assert {
    condition = (
      aws_ecs_service.autoscaled[0].desired_count == 0 &&
      aws_appautoscaling_target.this[0].min_capacity == 0 &&
      length(aws_appautoscaling_policy.utilization) == 0
    )
    error_message = "The service must be able to have no tasks at all, and only follow the queue."
  }

  assert {
    condition = (
      aws_appautoscaling_policy.queue_steps["out"].name == "orders-queue-out" &&
      aws_appautoscaling_policy.queue_steps["out"].policy_type == "StepScaling" &&
      aws_appautoscaling_policy.queue_steps["out"].resource_id == "service/main/orders" &&
      one(aws_appautoscaling_policy.queue_steps["out"].step_scaling_policy_configuration).adjustment_type == "ChangeInCapacity" &&
      one(aws_appautoscaling_policy.queue_steps["out"].step_scaling_policy_configuration).metric_aggregation_type == "Maximum" &&
      one(aws_appautoscaling_policy.queue_steps["out"].step_scaling_policy_configuration).cooldown == 60
    )
    error_message = "The policy must add tasks to the ones that run, and send what AWS would otherwise fill in by itself."
  }

  # The bounds are relative to the threshold of the alarm.
  assert {
    condition = toset([
      for step in one(aws_appautoscaling_policy.queue_steps["out"].step_scaling_policy_configuration).step_adjustment :
      "from ${step.metric_interval_lower_bound} to ${coalesce(step.metric_interval_upper_bound, "any")} add ${step.scaling_adjustment}"
    ]) == toset(["from 0 to 99 add 1", "from 99 to 499 add 3", "from 499 to any add 5"])
    error_message = "Each step must go up to the next one, with neither a gap nor an overlap, and the last one must have no end."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.queue_out[0].alarm_name == "orders-queue-out" &&
      aws_cloudwatch_metric_alarm.queue_out[0].namespace == "AWS/SQS" &&
      aws_cloudwatch_metric_alarm.queue_out[0].metric_name == "ApproximateNumberOfMessagesVisible" &&
      aws_cloudwatch_metric_alarm.queue_out[0].dimensions == tomap({ QueueName = "jobs" }) &&
      aws_cloudwatch_metric_alarm.queue_out[0].statistic == "Maximum" &&
      aws_cloudwatch_metric_alarm.queue_out[0].period == 60 &&
      aws_cloudwatch_metric_alarm.queue_out[0].evaluation_periods == 1 &&
      aws_cloudwatch_metric_alarm.queue_out[0].comparison_operator == "GreaterThanOrEqualToThreshold" &&
      aws_cloudwatch_metric_alarm.queue_out[0].threshold == 1 &&
      aws_cloudwatch_metric_alarm.queue_out[0].alarm_actions == toset(["arn:aws:autoscaling:ca-central-1:123456789012:scalingPolicy:out"])
    )
    error_message = "The policy must run as soon as the queue has the messages of the first step."
  }

  assert {
    condition     = aws_cloudwatch_metric_alarm.queue_out[0].treat_missing_data == "notBreaching"
    error_message = "A queue without metrics, unused for hours, must not start a task."
  }
}

run "removes_one_task_at_a_time_while_the_queue_is_empty" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 10
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  override_resource {
    target          = aws_appautoscaling_policy.queue_steps["in"]
    override_during = plan
    values          = { arn = "arn:aws:autoscaling:ca-central-1:123456789012:scalingPolicy:in" }
  }

  assert {
    condition = (
      aws_appautoscaling_policy.queue_steps["in"].name == "orders-queue-in" &&
      aws_appautoscaling_policy.queue_steps["in"].policy_type == "StepScaling" &&
      aws_appautoscaling_policy.queue_steps["in"].resource_id == "service/main/orders" &&
      one(aws_appautoscaling_policy.queue_steps["in"].step_scaling_policy_configuration).adjustment_type == "ChangeInCapacity" &&
      one(aws_appautoscaling_policy.queue_steps["in"].step_scaling_policy_configuration).metric_aggregation_type == "Maximum" &&
      one(aws_appautoscaling_policy.queue_steps["in"].step_scaling_policy_configuration).cooldown == 300
    )
    error_message = "The policy must remove tasks slowly, and send what AWS would otherwise fill in by itself."
  }

  assert {
    condition = [
      for step in one(aws_appautoscaling_policy.queue_steps["in"].step_scaling_policy_configuration).step_adjustment :
      "from ${coalesce(step.metric_interval_lower_bound, "any")} to ${step.metric_interval_upper_bound} add ${step.scaling_adjustment}"
    ] == ["from any to 0 add -1"]
    error_message = "The policy must remove a single task each time."
  }

  # A message leaves the visible ones as soon as a task receives it.
  assert {
    condition = {
      for query in aws_cloudwatch_metric_alarm.queue_in[0].metric_query :
      query.id => try("${one(query.metric).metric_name} of ${one(query.metric).dimensions.QueueName}, ${one(query.metric).stat} in ${one(query.metric).period}s", query.expression)
      } == {
      visible     = "ApproximateNumberOfMessagesVisible of jobs, Maximum in 60s"
      in_progress = "ApproximateNumberOfMessagesNotVisible of jobs, Maximum in 60s"
      unfinished  = "visible + in_progress"
    }
    error_message = "A message that a task is working on must count, or the task could be stopped in the middle of it."
  }

  assert {
    condition = [
      for query in aws_cloudwatch_metric_alarm.queue_in[0].metric_query : query.id if query.return_data
    ] == ["unfinished"]
    error_message = "The alarm must watch the sum of the messages."
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.queue_in[0].alarm_name == "orders-queue-in" &&
      aws_cloudwatch_metric_alarm.queue_in[0].comparison_operator == "LessThanOrEqualToThreshold" &&
      aws_cloudwatch_metric_alarm.queue_in[0].threshold == 0 &&
      aws_cloudwatch_metric_alarm.queue_in[0].evaluation_periods == 5 &&
      aws_cloudwatch_metric_alarm.queue_in[0].treat_missing_data == "notBreaching" &&
      aws_cloudwatch_metric_alarm.queue_in[0].alarm_actions == toset(["arn:aws:autoscaling:ca-central-1:123456789012:scalingPolicy:in"])
    )
    error_message = "The policy must only run after five minutes in a row of an empty queue."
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

run "tags_the_target_group_and_the_rule_and_not_the_rules_of_the_groups" {
  command = plan

  variables {
    port           = 8080
    security_group = { vpc_id = "vpc-main", egress_rules = {} }
    load_balancer  = { rule = var.listener_rule, security_group = { id = "sg-load-balancer" } }
    tags           = { team = "orders" }
  }

  assert {
    condition = (
      aws_lb_target_group.this[0].tags == tomap({ team = "orders" }) &&
      aws_lb_listener_rule.this[0].tags == tomap({ team = "orders" })
    )
    error_message = "The target group and the listener rule must have the given tags."
  }

  assert {
    condition = (
      aws_vpc_security_group_ingress_rule.load_balancer["8080"].tags == null &&
      aws_vpc_security_group_egress_rule.load_balancer["8080"].tags == null
    )
    error_message = "The rules of the two security groups must have no tags."
  }
}

run "tags_the_target_group_and_the_listener_of_a_network_load_balancer" {
  command = plan

  variables {
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main" }
    tags          = { team = "orders" }
  }

  assert {
    condition = (
      aws_lb_target_group.this[0].tags == tomap({ team = "orders" }) &&
      aws_lb_listener.this[0].tags == tomap({ team = "orders" })
    )
    error_message = "The target group and the listener must have the given tags."
  }
}

run "tags_the_scaling_target" {
  command = plan

  variables {
    tags        = { team = "orders" }
    autoscaling = { min_capacity = 1, max_capacity = 2, cpu_target = 60 }
  }

  assert {
    condition     = aws_appautoscaling_target.this[0].tags == tomap({ team = "orders" })
    error_message = "The scaling target must have the given tags."
  }
}

run "tags_the_alarms_of_the_queue" {
  command = plan

  variables {
    tags = { team = "orders" }
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  assert {
    condition = (
      aws_cloudwatch_metric_alarm.queue_out[0].tags == tomap({ team = "orders" }) &&
      aws_cloudwatch_metric_alarm.queue_in[0].tags == tomap({ team = "orders" })
    )
    error_message = "Both alarms must have the given tags."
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

run "identifies_a_service_with_scaling_in_the_same_outputs" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2, cpu_target = 60 }
  }

  override_resource {
    target          = aws_ecs_service.autoscaled
    override_during = plan
    values          = { arn = "arn:aws:ecs:ca-central-1:123456789012:service/main/orders" }
  }

  assert {
    condition = (
      output.name == "orders" &&
      output.arn == "arn:aws:ecs:ca-central-1:123456789012:service/main/orders"
    )
    error_message = "The outputs must identify the service, whichever block it comes from."
  }
}

run "identifies_what_it_creates_behind_a_load_balancer_in_the_outputs" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
  }

  override_resource {
    target          = aws_lb_target_group.this
    override_during = plan
    values = {
      arn        = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders-6641/73e2d6bc24d8a067"
      arn_suffix = "targetgroup/orders-6641/73e2d6bc24d8a067"
    }
  }

  override_resource {
    target          = aws_lb_listener_rule.this
    override_during = plan
    values          = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener-rule/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2/9683b2d02a6cabee" }
  }

  assert {
    condition = (
      output.target_group_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders-6641/73e2d6bc24d8a067" &&
      output.target_group_arn_suffix == "targetgroup/orders-6641/73e2d6bc24d8a067"
    )
    error_message = "The outputs must identify the target group, also in the form that its metrics use."
  }

  assert {
    condition     = output.listener_rule_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener-rule/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2/9683b2d02a6cabee"
    error_message = "The output must identify the listener rule."
  }

  assert {
    condition     = output.listener_arn == null
    error_message = "The output must be null when the listener is not one that the module creates."
  }
}

run "identifies_what_it_creates_behind_a_network_load_balancer_in_the_outputs" {
  command = plan

  variables {
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main" }
  }

  override_resource {
    target          = aws_lb_target_group.this
    override_during = plan
    values = {
      arn        = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders-fddb/73e2d6bc24d8a067"
      arn_suffix = "targetgroup/orders-fddb/73e2d6bc24d8a067"
    }
  }

  override_resource {
    target          = aws_lb_listener.this
    override_during = plan
    values          = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/net/main/50dc6c495c0c9188/f2f7dc8efc522ab2" }
  }

  assert {
    condition = (
      output.target_group_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders-fddb/73e2d6bc24d8a067" &&
      output.target_group_arn_suffix == "targetgroup/orders-fddb/73e2d6bc24d8a067" &&
      output.listener_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/net/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
    )
    error_message = "The outputs must identify the target group and the listener."
  }

  assert {
    condition     = output.listener_rule_arn == null
    error_message = "The output must be null when the module creates no rule."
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

run "rejects_a_name_ecr_does_not_accept_when_it_builds" {
  command = plan

  variables {
    name  = "Orders"
    image = null
    build = { source_dir = "tests/source" }
  }

  expect_failures = [var.name]
}

run "rejects_a_name_too_long_for_a_target_group" {
  command = plan

  variables {
    name          = "orders-of-the-north-region-1"
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
  }

  expect_failures = [var.name]
}

run "rejects_a_name_with_an_underscore_behind_a_listener_rule" {
  command = plan

  variables {
    name          = "orders_api"
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
  }

  expect_failures = [var.name]
}

run "rejects_a_name_that_ends_with_a_hyphen_behind_a_listener_rule" {
  command = plan

  variables {
    name          = "orders-"
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
  }

  expect_failures = [var.name]
}

run "rejects_a_name_too_long_for_a_target_group_of_a_network_load_balancer" {
  command = plan

  variables {
    name          = "orders-of-the-north-region-1"
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main" }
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

run "rejects_a_service_without_an_image" {
  command = plan

  variables {
    image = null
  }

  expect_failures = [var.image]
}

run "rejects_an_image_next_to_a_build" {
  command = plan

  variables {
    build = { source_dir = "tests/source" }
  }

  expect_failures = [var.image]
}

run "rejects_an_empty_image" {
  command = plan

  variables {
    image = ""
  }

  expect_failures = [var.image]
}

run "rejects_a_directory_without_the_dockerfile" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", dockerfile = "docker/Dockerfile" }
  }

  expect_failures = [var.build]
}

run "rejects_a_build_argument_without_a_value" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", args = { VERSION = null } }
  }

  expect_failures = [var.build]
}

run "rejects_a_fraction_of_images_to_keep" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", keep_images = 1.5 }
  }

  expect_failures = [var.build]
}

run "rejects_an_alias_of_the_key_of_the_repository" {
  command = plan

  variables {
    image = null
    build = { source_dir = "tests/source", kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:alias/orders" }
  }

  expect_failures = [var.build]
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

run "rejects_a_weight_above_1000" {
  command = plan

  variables {
    capacity_provider_strategy = [{ capacity_provider = "FARGATE", weight = 1001 }]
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

run "rejects_a_health_check_every_301_seconds" {
  command = plan

  variables {
    health_check = { command = ["CMD", "/healthy"], interval = 301 }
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

run "rejects_a_health_check_with_11_retries" {
  command = plan

  variables {
    health_check = { command = ["CMD", "/healthy"], retries = 11 }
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

run "rejects_port_0" {
  command = plan

  variables {
    port = 0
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

run "rejects_a_negative_minimum_of_tasks" {
  command = plan

  variables {
    autoscaling = { min_capacity = -1, max_capacity = 2, cpu_target = 60 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_maximum_of_no_tasks" {
  command = plan

  variables {
    autoscaling = { min_capacity = 0, max_capacity = 0, cpu_target = 60 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_maximum_below_the_minimum" {
  command = plan

  variables {
    autoscaling = { min_capacity = 3, max_capacity = 2, cpu_target = 60 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_scaling_without_a_target" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_cpu_target_above_100" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2, cpu_target = 101 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_memory_target_of_zero" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2, memory_target = 0 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_target_of_no_requests" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
    autoscaling   = { min_capacity = 1, max_capacity = 2, requests_target = 0 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_requests_target_without_a_load_balancer" {
  command = plan

  variables {
    autoscaling = { min_capacity = 1, max_capacity = 2, requests_target = 1000 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_requests_target_for_a_target_group_that_already_exists" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { target_group_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067" }
    autoscaling   = { min_capacity = 1, max_capacity = 2, requests_target = 1000 }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_queue_with_a_minimum_of_no_tasks" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue        = { name = "jobs", backlog_per_task = 100 }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_queue_url_in_place_of_its_name" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 1
      max_capacity = 2
      queue        = { name = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs", backlog_per_task = 100 }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_queue_without_a_name" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 1
      max_capacity = 2
      queue        = { name = null, backlog_per_task = 100 }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_backlog_of_no_messages" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 1
      max_capacity = 2
      queue        = { name = "jobs", backlog_per_task = 0 }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_queue_without_a_backlog" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 1
      max_capacity = 2
      queue        = { name = "jobs", backlog_per_task = null }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_along_with_another_target" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      cpu_target   = 60
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_along_with_requests_target" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main" }
    autoscaling = {
      min_capacity    = 0
      max_capacity    = 2
      requests_target = 1000
      queue_steps     = { name = "jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_along_with_queue" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 1
      max_capacity = 2
      queue        = { name = "jobs", backlog_per_task = 100 }
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_with_a_queue_arn" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "arn:aws:sqs:ca-central-1:123456789012:jobs", scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_without_the_name_of_the_queue" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = null, scale_out = [{ messages = 1, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_without_a_step" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_queue_steps_without_the_list_of_steps" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = null }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_step_of_no_messages" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = 0, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_step_without_messages" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = null, add = 1 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_steps_out_of_order" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = 100, add = 1 }, { messages = 100, add = 5 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_step_that_adds_no_task" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = 0 }] }
    }
  }

  expect_failures = [var.autoscaling]
}

run "rejects_a_step_without_tasks_to_add" {
  command = plan

  variables {
    autoscaling = {
      min_capacity = 0
      max_capacity = 2
      queue_steps  = { name = "jobs", scale_out = [{ messages = 1, add = null }] }
    }
  }

  expect_failures = [var.autoscaling]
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

run "rejects_a_rule_for_a_target_group_that_already_exists" {
  command = plan

  variables {
    port           = 8080
    security_group = { vpc_id = "vpc-main", egress_rules = {} }
    load_balancer = {
      target_group_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/orders/73e2d6bc24d8a067"
      rule             = var.listener_rule
    }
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

run "rejects_a_target_group_without_a_vpc" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_writing_rules_in_a_group_that_the_module_does_not_create" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", security_group = { id = "sg-load-balancer" } }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_load_balancer_security_group_without_an_id" {
  command = plan

  variables {
    port           = 8080
    security_group = { vpc_id = "vpc-main", egress_rules = {} }
    load_balancer  = { rule = var.listener_rule, security_group = { id = null } }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_the_arn_of_a_listener_of_a_network_load_balancer" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      vpc_id = "vpc-main"
      rule   = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/net/main/50dc6c495c0c9188/f2f7dc8efc522ab2", hosts = ["orders.example.com"] }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_rule_without_the_arn_of_its_listener" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = { listener_arn = null, hosts = ["orders.example.com"] }, vpc_id = "vpc-main" }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_rule_without_a_host_or_a_path" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      vpc_id = "vpc-main"
      rule   = { listener_arn = var.listener_rule.listener_arn, hosts = [], paths = [] }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_priority_0" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      vpc_id = "vpc-main"
      rule   = { listener_arn = var.listener_rule.listener_arn, hosts = ["orders.example.com"], priority = 0 }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_priority_above_50000" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      vpc_id = "vpc-main"
      rule   = { listener_arn = var.listener_rule.listener_arn, hosts = ["orders.example.com"], priority = 50001 }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_fraction_of_priority" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      vpc_id = "vpc-main"
      rule   = { listener_arn = var.listener_rule.listener_arn, hosts = ["orders.example.com"], priority = 1.5 }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_domain_in_place_of_the_arn_of_its_certificate" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      vpc_id = "vpc-main"
      rule   = { listener_arn = var.listener_rule.listener_arn, hosts = ["orders.example.com"], certificate = { arn = "orders.example.com" } }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_certificate_without_an_arn" {
  command = plan

  variables {
    port = 8080
    load_balancer = {
      vpc_id = "vpc-main"
      rule   = { listener_arn = var.listener_rule.listener_arn, hosts = ["orders.example.com"], certificate = { arn = null } }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_protocol_of_a_network_load_balancer" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", protocol = "TCP" }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_an_unknown_protocol_version" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", protocol_version = "HTTP3" }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_deregistration_delay_above_an_hour" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", deregistration_delay = 3601 }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_target_health_check_of_a_relative_path" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { path = "health" } }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_target_health_check_that_expects_a_server_error" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { matcher = "200,503" } }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_target_health_check_that_expects_words" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { matcher = "OK" } }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_target_health_check_that_expects_an_http_code_over_grpc" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", protocol_version = "GRPC", health_check = { matcher = "200" } }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_target_health_check_every_4_seconds" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { interval = 4, timeout = 2 } }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_target_health_check_that_times_out_after_1_second" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { timeout = 1 } }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_target_health_check_that_lasts_as_long_as_its_interval" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { interval = 10, timeout = 10 } }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_target_that_is_healthy_after_11_checks" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { healthy_threshold = 11 } }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_target_that_is_unhealthy_after_1_check" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { unhealthy_threshold = 1 } }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_rule_along_with_a_listener" {
  command = plan

  variables {
    port          = 6379
    load_balancer = { rule = var.listener_rule, listener = var.network_listener, vpc_id = "vpc-main" }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_the_protocol_of_a_rule_along_with_a_listener" {
  command = plan

  variables {
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main", protocol = "HTTPS" }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_the_protocol_version_of_a_rule_along_with_a_listener" {
  command = plan

  variables {
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main", protocol_version = "HTTP2" }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_listener_without_a_vpc_for_its_target_group" {
  command = plan

  variables {
    port          = 6379
    load_balancer = { listener = var.network_listener }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_listener_in_an_application_load_balancer" {
  command = plan

  variables {
    port = 6379
    load_balancer = {
      vpc_id = "vpc-main"
      listener = {
        load_balancer_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/main/50dc6c495c0c9188"
        port              = 6379
      }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_listener_without_the_arn_of_its_load_balancer" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { listener = { load_balancer_arn = null, port = 6379 }, vpc_id = "vpc-main" }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_listener_without_a_port" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { listener = { load_balancer_arn = var.network_listener.load_balancer_arn, port = null }, vpc_id = "vpc-main" }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_listener_on_port_0" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { listener = { load_balancer_arn = var.network_listener.load_balancer_arn, port = 0 }, vpc_id = "vpc-main" }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_listener_on_a_port_above_65535" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { listener = { load_balancer_arn = var.network_listener.load_balancer_arn, port = 65536 }, vpc_id = "vpc-main" }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_listener_on_a_fraction_of_a_port" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { listener = { load_balancer_arn = var.network_listener.load_balancer_arn, port = 80.5 }, vpc_id = "vpc-main" }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_udp_listener" {
  command = plan

  variables {
    port = 6379
    load_balancer = {
      vpc_id = "vpc-main"
      listener = {
        load_balancer_arn = var.network_listener.load_balancer_arn
        port              = 6379
        protocol          = "UDP"
      }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_tls_listener_without_a_certificate" {
  command = plan

  variables {
    port = 6379
    load_balancer = {
      vpc_id = "vpc-main"
      listener = {
        load_balancer_arn = var.network_listener.load_balancer_arn
        port              = 6380
        protocol          = "TLS"
      }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_certificate_in_a_tcp_listener" {
  command = plan

  variables {
    port = 6379
    load_balancer = {
      vpc_id = "vpc-main"
      listener = {
        load_balancer_arn = var.network_listener.load_balancer_arn
        port              = 6379
        certificate_arn   = "arn:aws:iam::123456789012:server-certificate/orders"
      }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_the_name_of_a_certificate_in_place_of_its_arn" {
  command = plan

  variables {
    port = 6379
    load_balancer = {
      vpc_id = "vpc-main"
      listener = {
        load_balancer_arn = var.network_listener.load_balancer_arn
        port              = 6380
        protocol          = "TLS"
        certificate_arn   = "orders"
      }
    }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_tcp_health_check_that_expects_an_http_code" {
  command = plan

  variables {
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main", health_check = { matcher = "200" } }
  }

  expect_failures = [var.load_balancer]
}

run "rejects_a_health_check_that_expects_code_600_behind_a_network_load_balancer" {
  command = plan

  variables {
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main", health_check = { path = "/", matcher = "600" } }
  }

  expect_failures = [var.load_balancer]
}
