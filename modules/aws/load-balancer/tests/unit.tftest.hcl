mock_provider "aws" {}

variables {
  name               = "main"
  type               = "application"
  subnet_ids         = ["subnet-a", "subnet-b"]
  security_group_ids = ["sg-main"]
  http               = { redirect_to_https = false }
}

run "creates_a_private_and_protected_application_load_balancer_by_default" {
  command = plan

  assert {
    condition     = aws_lb.this.name == "main" && aws_lb.this.load_balancer_type == "application"
    error_message = "The load balancer must have exactly the given name and the given type."
  }

  assert {
    condition     = aws_lb.this.internal
    error_message = "The load balancer must have no public address by default."
  }

  assert {
    condition     = aws_lb.this.enable_deletion_protection
    error_message = "The load balancer must be protected against deletion by default."
  }

  assert {
    condition     = aws_lb.this.subnets == toset(["subnet-a", "subnet-b"])
    error_message = "The load balancer must be in the given subnets."
  }

  assert {
    condition     = aws_lb.this.security_groups == toset(["sg-main"])
    error_message = "The load balancer must have only the given security groups."
  }
}

run "refuses_malformed_requests_by_default" {
  command = plan

  assert {
    condition     = aws_lb.this.drop_invalid_header_fields
    error_message = "The load balancer must drop the headers that are not valid."
  }

  assert {
    condition     = aws_lb.this.desync_mitigation_mode == "defensive"
    error_message = "The load balancer must guard the services against ambiguous requests."
  }
}

run "serves_http2_on_ipv4_addresses_with_the_idle_timeout_of_aws" {
  command = plan

  assert {
    condition     = aws_lb.this.enable_http2 && aws_lb.this.ip_address_type == "ipv4"
    error_message = "The load balancer must accept HTTP/2 and have only IPv4 addresses."
  }

  assert {
    condition     = aws_lb.this.idle_timeout == null
    error_message = "The idle timeout must be left to AWS by default."
  }
}

run "answers_404_to_what_no_service_takes" {
  command = plan

  override_resource {
    target          = aws_lb.this
    override_during = plan
    values = {
      arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/main/50dc6c495c0c9188"
    }
  }

  assert {
    condition = (
      length(aws_lb_listener.http) == 1 &&
      aws_lb_listener.http[0].load_balancer_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/main/50dc6c495c0c9188"
    )
    error_message = "The load balancer must have one HTTP listener."
  }

  assert {
    condition     = aws_lb_listener.http[0].protocol == "HTTP" && aws_lb_listener.http[0].port == 80
    error_message = "The listener must take plain HTTP on port 80 by default."
  }

  assert {
    condition     = one(aws_lb_listener.http[0].default_action).type == "fixed-response"
    error_message = "The listener must send no request to a service by default."
  }

  assert {
    condition = (
      one(one(aws_lb_listener.http[0].default_action).fixed_response).status_code == "404" &&
      one(one(aws_lb_listener.http[0].default_action).fixed_response).message_body == null
    )
    error_message = "The default answer must be a 404 without a body."
  }
}

run "applies_the_options" {
  command = plan

  variables {
    security_group_ids = ["sg-main", "sg-partners"]
    http               = { port = 8080, redirect_to_https = false }
    idle_timeout       = 120
  }

  assert {
    condition     = aws_lb.this.security_groups == toset(["sg-main", "sg-partners"])
    error_message = "The load balancer must have every given security group."
  }

  assert {
    condition     = aws_lb_listener.http[0].port == 8080
    error_message = "The listener must use the given port."
  }

  assert {
    condition     = aws_lb.this.idle_timeout == 120
    error_message = "The load balancer must close idle connections after the given time."
  }
}

run "gives_up_the_deletion_protection_only_on_request" {
  command = plan

  variables {
    deletion_protection = false
  }

  assert {
    condition     = !aws_lb.this.enable_deletion_protection
    error_message = "The protection must be off when deletion_protection is false."
  }
}

# Out of the real apply for being a security boundary: the test role denies a load balancer with a
# public address.
run "opens_the_load_balancer_to_the_internet_only_on_request" {
  command = plan

  variables {
    internal = false
  }

  assert {
    condition     = !aws_lb.this.internal
    error_message = "The load balancer must have public addresses when internal is false."
  }
}

run "null_takes_the_defaults" {
  command = plan

  variables {
    internal            = null
    deletion_protection = null
    http                = { port = null, redirect_to_https = false }
    tags                = null
  }

  assert {
    condition     = aws_lb.this.internal && aws_lb.this.enable_deletion_protection
    error_message = "A null must not make the load balancer public or let it be deleted."
  }

  assert {
    condition     = aws_lb_listener.http[0].port == 80
    error_message = "A null port must be the one of HTTP."
  }

  assert {
    condition     = length(aws_lb.this.tags) == 0
    error_message = "A null must add no tag."
  }
}

run "tags_the_load_balancer_and_its_listener" {
  command = plan

  variables {
    tags = { team = "platform" }
  }

  assert {
    condition     = aws_lb.this.tags == tomap({ team = "platform" })
    error_message = "The load balancer must have the given tags."
  }

  assert {
    condition     = aws_lb_listener.http[0].tags == tomap({ team = "platform" })
    error_message = "The listener must have the given tags."
  }
}

run "identifies_what_it_creates_in_the_outputs" {
  command = plan

  override_resource {
    target          = aws_lb.this
    override_during = plan
    values = {
      arn        = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/main/50dc6c495c0c9188"
      arn_suffix = "app/main/50dc6c495c0c9188"
      dns_name   = "internal-main-1234567890.ca-central-1.elb.amazonaws.com"
      zone_id    = "ZQSVJUPU6J1EY"
      vpc_id     = "vpc-main"
    }
  }

  override_resource {
    target          = aws_lb_listener.http
    override_during = plan
    values = {
      arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
    }
  }

  assert {
    condition = (
      output.name == "main" &&
      output.arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/main/50dc6c495c0c9188" &&
      output.arn_suffix == "app/main/50dc6c495c0c9188"
    )
    error_message = "The outputs must identify the load balancer."
  }

  assert {
    condition = (
      output.dns_name == "internal-main-1234567890.ca-central-1.elb.amazonaws.com" &&
      output.zone_id == "ZQSVJUPU6J1EY"
    )
    error_message = "The outputs must have what a domain record needs."
  }

  assert {
    condition = (
      output.vpc_id == "vpc-main" &&
      output.http_listener_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
    )
    error_message = "The outputs must have what a service needs to add its rule."
  }
}

run "accepts_a_name_of_32_characters" {
  command = plan

  variables {
    name = join("", [for _ in range(32) : "x"])
  }

  assert {
    condition     = aws_lb.this.name == "xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
    error_message = "The longest name AWS accepts must be accepted, and used as it is."
  }
}

run "rejects_a_name_with_an_invalid_character" {
  command = plan

  variables {
    name = "main_api"
  }

  expect_failures = [var.name]
}

run "rejects_a_name_that_ends_with_a_hyphen" {
  command = plan

  variables {
    name = "main-"
  }

  expect_failures = [var.name]
}

run "rejects_a_name_of_33_characters" {
  command = plan

  variables {
    name = join("", [for _ in range(33) : "x"])
  }

  expect_failures = [var.name]
}

run "rejects_a_name_that_starts_with_internal" {
  command = plan

  variables {
    name = "internal-main"
  }

  expect_failures = [var.name]
}

run "rejects_an_unknown_type" {
  command = plan

  variables {
    type = "gateway"
  }

  expect_failures = [var.type]
}

run "rejects_a_load_balancer_without_a_security_group" {
  command = plan

  variables {
    security_group_ids = []
  }

  expect_failures = [var.security_group_ids]
}

run "rejects_an_application_load_balancer_without_a_listener" {
  command = plan

  variables {
    http = null
  }

  expect_failures = [var.http]
}

run "rejects_a_redirect_without_an_https_listener" {
  command = plan

  variables {
    http = {}
  }

  expect_failures = [var.http]
}
