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

run "rejects_a_negative_deregistration_delay" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", deregistration_delay = -1 }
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

run "rejects_a_target_health_check_that_expects_a_code_below_200" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { matcher = "199" } }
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

run "rejects_a_target_health_check_every_301_seconds" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { interval = 301 } }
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

run "rejects_a_target_health_check_that_times_out_after_121_seconds" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { interval = 300, timeout = 121 } }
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

run "rejects_a_target_that_is_healthy_after_1_check" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { healthy_threshold = 1 } }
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

run "rejects_a_target_that_is_unhealthy_after_11_checks" {
  command = plan

  variables {
    port          = 8080
    load_balancer = { rule = var.listener_rule, vpc_id = "vpc-main", health_check = { unhealthy_threshold = 11 } }
  }

  expect_failures = [var.load_balancer]
}
