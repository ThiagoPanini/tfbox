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

# Written out for the same reason as in listener_rule.tftest.hcl.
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

run "rejects_a_name_too_long_for_a_target_group_of_a_network_load_balancer" {
  command = plan

  variables {
    name          = "orders-of-the-north-region-1"
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main" }
  }

  expect_failures = [var.name]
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

run "changes_a_tcp_health_check" {
  command = plan

  variables {
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main", health_check = { interval = 60 } }
  }

  assert {
    condition     = aws_lb_target_group.this[0].health_check[0].protocol == "TCP" && aws_lb_target_group.this[0].health_check[0].interval == 60
    error_message = "A health check without a path must stay over TCP, with the given interval."
  }
}

run "rejects_a_health_check_that_expects_code_600_behind_a_network_load_balancer" {
  command = plan

  variables {
    port          = 6379
    load_balancer = { listener = var.network_listener, vpc_id = "vpc-main", health_check = { path = "/", matcher = "600" } }
  }

  expect_failures = [var.load_balancer]
}
