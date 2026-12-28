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

  assert {
    condition     = length(aws_security_group.this) == 0
    error_message = "The module must create no security group by default."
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

run "turns_every_log_off_by_default" {
  command = plan

  # A plan with a simulated provider cannot show what a missing block does to a log that was on.
  assert {
    condition = (
      length(aws_lb.this.access_logs) == 1 &&
      length(aws_lb.this.connection_logs) == 1 &&
      length(aws_lb.this.health_check_logs) == 1
    )
    error_message = "Each log must be declared, even when it is off."
  }

  assert {
    condition = (
      !aws_lb.this.access_logs[0].enabled &&
      !aws_lb.this.connection_logs[0].enabled &&
      !aws_lb.this.health_check_logs[0].enabled
    )
    error_message = "The load balancer must send no log by default."
  }
}

run "sends_only_the_access_logs_to_a_given_bucket" {
  command = plan

  variables {
    logs = { bucket = "main-logs" }
  }

  assert {
    condition = (
      aws_lb.this.access_logs[0].enabled &&
      aws_lb.this.access_logs[0].bucket == "main-logs" &&
      aws_lb.this.access_logs[0].prefix == null
    )
    error_message = "The access logs must go to the given bucket, without a prefix."
  }

  assert {
    condition     = !aws_lb.this.connection_logs[0].enabled && !aws_lb.this.health_check_logs[0].enabled
    error_message = "The connection and health check logs must be asked for."
  }
}

run "sends_every_log_under_the_given_prefix" {
  command = plan

  variables {
    logs = {
      bucket       = "main-logs"
      prefix       = "main"
      connection   = true
      health_check = true
    }
  }

  assert {
    condition = (
      aws_lb.this.access_logs[0].enabled &&
      aws_lb.this.access_logs[0].bucket == "main-logs" &&
      aws_lb.this.access_logs[0].prefix == "main"
    )
    error_message = "The access logs must go to the given bucket, under the given prefix."
  }

  assert {
    condition = (
      aws_lb.this.connection_logs[0].enabled &&
      aws_lb.this.connection_logs[0].bucket == "main-logs" &&
      aws_lb.this.connection_logs[0].prefix == "main"
    )
    error_message = "The connection logs must go to the given bucket, under the given prefix."
  }

  assert {
    condition = (
      aws_lb.this.health_check_logs[0].enabled &&
      aws_lb.this.health_check_logs[0].bucket == "main-logs" &&
      aws_lb.this.health_check_logs[0].prefix == "main"
    )
    error_message = "The health check logs must go to the given bucket, under the given prefix."
  }
}

run "sends_the_connection_logs_alone" {
  command = plan

  variables {
    logs = {
      bucket     = "main-logs"
      access     = false
      connection = true
    }
  }

  assert {
    condition = (
      !aws_lb.this.access_logs[0].enabled &&
      aws_lb.this.connection_logs[0].enabled &&
      !aws_lb.this.health_check_logs[0].enabled
    )
    error_message = "Only the connection logs must be on."
  }
}

run "sends_the_health_check_logs_alone" {
  command = plan

  variables {
    logs = {
      bucket       = "main-logs"
      access       = false
      health_check = true
    }
  }

  assert {
    condition = (
      !aws_lb.this.access_logs[0].enabled &&
      !aws_lb.this.connection_logs[0].enabled &&
      aws_lb.this.health_check_logs[0].enabled
    )
    error_message = "Only the health check logs must be on."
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
    condition     = length(aws_lb_listener.https) == 0
    error_message = "Nothing must take HTTPS unless https is given."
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

run "takes_https_with_only_the_arn_of_the_certificate" {
  command = plan

  variables {
    https = { certificate_arn = "arn:aws:acm:ca-central-1:123456789012:certificate/12345678-1234-1234-1234-123456789012" }
    http  = null
  }

  override_resource {
    target          = aws_lb.this
    override_during = plan
    values = {
      arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/main/50dc6c495c0c9188"
    }
  }

  assert {
    condition = (
      length(aws_lb_listener.https) == 1 &&
      aws_lb_listener.https[0].load_balancer_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/main/50dc6c495c0c9188"
    )
    error_message = "The load balancer must have one HTTPS listener."
  }

  assert {
    condition     = aws_lb_listener.https[0].protocol == "HTTPS" && aws_lb_listener.https[0].port == 443
    error_message = "The listener must take HTTPS on port 443 by default."
  }

  assert {
    condition     = aws_lb_listener.https[0].certificate_arn == "arn:aws:acm:ca-central-1:123456789012:certificate/12345678-1234-1234-1234-123456789012"
    error_message = "The default certificate of the listener must be the given one."
  }

  assert {
    condition     = aws_lb_listener.https[0].ssl_policy == "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
    error_message = "The listener must use the security policy that AWS recommends, and not the one of 2016 that a missing value brings."
  }

  assert {
    condition = (
      one(aws_lb_listener.https[0].default_action).type == "fixed-response" &&
      one(one(aws_lb_listener.https[0].default_action).fixed_response).status_code == "404" &&
      one(one(aws_lb_listener.https[0].default_action).fixed_response).message_body == null
    )
    error_message = "The default answer must be a 404 without a body."
  }

  assert {
    condition     = length(aws_lb_listener.http) == 0
    error_message = "Nothing must take plain HTTP unless http is given."
  }
}

run "redirects_plain_http_to_https" {
  command = plan

  variables {
    https = { certificate_arn = "arn:aws:acm:ca-central-1:123456789012:certificate/12345678-1234-1234-1234-123456789012", port = 8443 }
    http  = {}
  }

  assert {
    condition     = aws_lb_listener.http[0].protocol == "HTTP" && aws_lb_listener.http[0].port == 80
    error_message = "The listener that redirects must take plain HTTP on port 80 by default."
  }

  assert {
    condition = (
      one(aws_lb_listener.http[0].default_action).type == "redirect" &&
      length(one(aws_lb_listener.http[0].default_action).fixed_response) == 0
    )
    error_message = "The HTTP listener must only redirect."
  }

  assert {
    condition = (
      one(one(aws_lb_listener.http[0].default_action).redirect).protocol == "HTTPS" &&
      one(one(aws_lb_listener.http[0].default_action).redirect).port == "8443" &&
      one(one(aws_lb_listener.http[0].default_action).redirect).status_code == "HTTP_301"
    )
    error_message = "The client must be sent for good to the port of the HTTPS listener."
  }

  assert {
    condition     = one(aws_lb_listener.https[0].default_action).type == "fixed-response"
    error_message = "The HTTPS listener must keep the 404 for what no service takes."
  }
}

run "takes_plain_http_next_to_https_only_on_request" {
  command = plan

  variables {
    https = { certificate_arn = "arn:aws:acm:ca-central-1:123456789012:certificate/12345678-1234-1234-1234-123456789012" }
    http  = { redirect_to_https = false }
  }

  assert {
    condition = (
      one(one(aws_lb_listener.http[0].default_action).fixed_response).status_code == "404" &&
      one(one(aws_lb_listener.https[0].default_action).fixed_response).status_code == "404"
    )
    error_message = "Both listeners must take the rules of the services, and answer 404 to the rest."
  }

  assert {
    condition     = length(one(aws_lb_listener.http[0].default_action).redirect) == 0
    error_message = "The HTTP listener must not redirect when redirect_to_https is false."
  }
}

# Compared as JSON, where a null has no type.
run "creates_a_security_group_with_the_given_rules" {
  command = plan

  variables {
    security_group_ids = []
    security_group = {
      vpc_id = "vpc-main"
      ingress_rules = {
        office      = { description = "HTTPS from the office", ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "10.0.0.0/16" }
        office_ipv6 = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv6 = "2001:db8::/56" }
        cloudfront  = { ip_protocol = "tcp", from_port = 443, to_port = 443, prefix_list_id = "pl-cloudfront" }
        jobs        = { ip_protocol = "-1", referenced_security_group_id = "sg-jobs" }
      }
      egress_rules = {
        orders = { description = "To the service", ip_protocol = "tcp", from_port = 8080, to_port = 8090, referenced_security_group_id = "sg-orders" }
      }
    }
  }

  override_resource {
    target          = aws_security_group.this
    override_during = plan
    values          = { id = "sg-created" }
  }

  assert {
    condition     = aws_security_group.this[0].name == "main" && aws_security_group.this[0].vpc_id == "vpc-main"
    error_message = "The group must have the name of the load balancer and be in the given VPC."
  }

  assert {
    condition     = aws_lb.this.security_groups == toset(["sg-created"])
    error_message = "The created group must be enough, without an existing one."
  }

  assert {
    condition = jsonencode({
      for key, rule in aws_vpc_security_group_ingress_rule.this : key => [
        rule.security_group_id, rule.description, rule.ip_protocol, rule.from_port, rule.to_port,
        rule.cidr_ipv4, rule.cidr_ipv6, rule.prefix_list_id, rule.referenced_security_group_id,
      ]
      }) == jsonencode({
      office      = ["sg-created", "HTTPS from the office", "tcp", 443, 443, "10.0.0.0/16", null, null, null]
      office_ipv6 = ["sg-created", null, "tcp", 443, 443, null, "2001:db8::/56", null, null]
      cloudfront  = ["sg-created", null, "tcp", 443, 443, null, null, "pl-cloudfront", null]
      jobs        = ["sg-created", null, "-1", null, null, null, null, null, "sg-jobs"]
    })
    error_message = "The group must have each ingress rule as it was given, and no other."
  }

  assert {
    condition = jsonencode({
      for key, rule in aws_vpc_security_group_egress_rule.this : key => [
        rule.security_group_id, rule.description, rule.ip_protocol, rule.from_port, rule.to_port,
        rule.cidr_ipv4, rule.cidr_ipv6, rule.prefix_list_id, rule.referenced_security_group_id,
      ]
      }) == jsonencode({
      orders = ["sg-created", "To the service", "tcp", 8080, 8090, null, null, null, "sg-orders"]
    })
    error_message = "The group must have each egress rule as it was given, and no other."
  }
}

run "creates_no_rule_of_its_own" {
  command = plan

  variables {
    security_group = { vpc_id = "vpc-main", ingress_rules = {}, egress_rules = null }
  }

  override_resource {
    target          = aws_security_group.this
    override_during = plan
    values          = { id = "sg-created" }
  }

  assert {
    condition     = length(aws_vpc_security_group_ingress_rule.this) == 0 && length(aws_vpc_security_group_egress_rule.this) == 0
    error_message = "The group must let nothing in or out unless it is given a rule."
  }

  assert {
    condition     = aws_lb.this.security_groups == toset(["sg-main", "sg-created"])
    error_message = "The load balancer must have the created group next to the existing ones."
  }
}

# The example takes from other resources the certificate, the VPC, the group of a rule and the bucket.
run "accepts_what_is_only_known_at_the_apply" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix = "tfbox-test-12345-1-lb-"
  }

  override_data {
    target = data.aws_vpc.default
    values = { cidr_block = "10.0.0.0/16" }
  }

  override_data {
    target = data.aws_subnets.default
    values = { ids = ["subnet-a", "subnet-b"] }
  }

  override_data {
    target = data.aws_subnet.default
    values = { cidr_block = "10.0.0.0/20" }
  }

  assert {
    condition     = output.name == "tfbox-test-12345-1-lb-complete" && output.network_load_balancer_name == "tfbox-test-12345-1-lb-network"
    error_message = "The plan must not need the ARN of a certificate that does not exist yet, and the names must fit the prefix the CI gives."
  }
}

run "applies_the_options" {
  command = plan

  variables {
    security_group_ids = ["sg-main", "sg-partners"]
    https = {
      certificate_arn = "arn:aws:iam::123456789012:server-certificate/main"
      ssl_policy      = "ELBSecurityPolicy-TLS13-1-3-PQ-2025-09"
      port            = 8443
    }
    http         = { port = 8080, redirect_to_https = false }
    idle_timeout = 120
  }

  assert {
    condition     = aws_lb.this.security_groups == toset(["sg-main", "sg-partners"])
    error_message = "The load balancer must have every given security group."
  }

  assert {
    condition     = aws_lb_listener.http[0].port == 8080 && aws_lb_listener.https[0].port == 8443
    error_message = "Each listener must use the given port."
  }

  assert {
    condition = (
      aws_lb_listener.https[0].certificate_arn == "arn:aws:iam::123456789012:server-certificate/main" &&
      aws_lb_listener.https[0].ssl_policy == "ELBSecurityPolicy-TLS13-1-3-PQ-2025-09"
    )
    error_message = "The HTTPS listener must use the given certificate, which can come from IAM, and the given security policy."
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

run "has_no_web_acl_by_default" {
  command = plan

  assert {
    condition     = length(aws_wafv2_web_acl_association.this) == 0
    error_message = "The module must associate no web ACL by default."
  }
}

run "puts_the_web_acl_in_front_of_the_load_balancer" {
  command = plan

  variables {
    web_acl = { arn = "arn:aws:wafv2:ca-central-1:123456789012:regional/webacl/portal/11111111-1111-1111-1111-111111111111" }
  }

  override_resource {
    target          = aws_lb.this
    override_during = plan
    values          = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/main/50dc6c495c0c9188" }
  }

  assert {
    condition = (
      aws_wafv2_web_acl_association.this[0].resource_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/main/50dc6c495c0c9188" &&
      aws_wafv2_web_acl_association.this[0].web_acl_arn == "arn:aws:wafv2:ca-central-1:123456789012:regional/webacl/portal/11111111-1111-1111-1111-111111111111"
    )
    error_message = "The module must associate the given web ACL with the load balancer."
  }

  assert {
    condition     = !aws_lb.this.enable_waf_fail_open
    error_message = "By default, a load balancer that cannot reach AWS WAF must pass no request on."
  }
}

run "passes_the_requests_without_the_waf_only_on_request" {
  command = plan

  variables {
    web_acl = { arn = "arn:aws:wafv2:ca-central-1:123456789012:regional/webacl/portal/11111111-1111-1111-1111-111111111111", fail_open = true }
  }

  assert {
    condition     = aws_lb.this.enable_waf_fail_open
    error_message = "With fail_open, a load balancer that cannot reach AWS WAF must pass the requests on."
  }
}

run "creates_a_private_and_protected_network_load_balancer_by_default" {
  command = plan

  variables {
    type = "network"
    http = null
  }

  assert {
    condition     = aws_lb.this.name == "main" && aws_lb.this.load_balancer_type == "network"
    error_message = "The load balancer must have exactly the given name and the given type."
  }

  assert {
    condition     = aws_lb.this.internal && aws_lb.this.ip_address_type == "ipv4"
    error_message = "The load balancer must have no public address by default, and only IPv4 ones."
  }

  assert {
    condition     = aws_lb.this.enable_deletion_protection
    error_message = "The load balancer must be protected against deletion by default."
  }

  assert {
    condition     = aws_lb.this.security_groups == toset(["sg-main"])
    error_message = "The load balancer must have the given security groups, because AWS accepts none later."
  }

  assert {
    condition     = length(aws_lb_listener.http) == 0 && length(aws_lb_listener.https) == 0
    error_message = "Nothing must listen until a service brings its port."
  }
}

run "creates_the_security_group_of_a_network_load_balancer" {
  command = plan

  variables {
    type               = "network"
    http               = null
    security_group_ids = []
    security_group = {
      vpc_id        = "vpc-main"
      ingress_rules = { clients = { ip_protocol = "tcp", from_port = 5432, to_port = 5432, cidr_ipv4 = "10.0.0.0/16" } }
    }
  }

  override_resource {
    target          = aws_security_group.this
    override_during = plan
    values          = { id = "sg-created" }
  }

  assert {
    condition     = aws_lb.this.security_groups == toset(["sg-created"])
    error_message = "The created group must be enough, without an existing one."
  }

  assert {
    condition     = keys(aws_vpc_security_group_ingress_rule.this) == ["clients"] && length(aws_vpc_security_group_egress_rule.this) == 0
    error_message = "The group must have the given rule, and no other."
  }
}

run "maps_each_subnet_of_a_network_load_balancer" {
  command = plan

  variables {
    type = "network"
    http = null
  }

  assert {
    condition = jsonencode({
      for mapping in aws_lb.this.subnet_mapping : mapping.subnet_id => [mapping.allocation_id, mapping.private_ipv4_address]
      }) == jsonencode({
      subnet-a = [null, null]
      subnet-b = [null, null]
    })
    error_message = "Each subnet must have a mapping even without a fixed address, so that adding one does not change the argument."
  }
}

run "gives_a_network_load_balancer_the_fixed_private_addresses" {
  command = plan

  variables {
    type      = "network"
    http      = null
    addresses = { subnet-b = { private_ipv4_address = "10.0.16.10" } }
  }

  assert {
    condition = jsonencode({
      for mapping in aws_lb.this.subnet_mapping : mapping.subnet_id => [mapping.allocation_id, mapping.private_ipv4_address]
      }) == jsonencode({
      subnet-a = [null, null]
      subnet-b = [null, "10.0.16.10"]
    })
    error_message = "Only the given subnet must have the given address."
  }
}

# Out of the real apply for being a security boundary: an Elastic IP is only for a load balancer with a
# public address, which the test role denies.
run "gives_a_network_load_balancer_the_elastic_ips" {
  command = plan

  variables {
    type     = "network"
    http     = null
    internal = false
    addresses = {
      subnet-a = { allocation_id = "eipalloc-a" }
      subnet-b = { allocation_id = "eipalloc-b" }
    }
  }

  assert {
    condition     = !aws_lb.this.internal
    error_message = "The load balancer must have public addresses when internal is false."
  }

  assert {
    condition = jsonencode({
      for mapping in aws_lb.this.subnet_mapping : mapping.subnet_id => [mapping.allocation_id, mapping.private_ipv4_address]
      }) == jsonencode({
      subnet-a = ["eipalloc-a", null]
      subnet-b = ["eipalloc-b", null]
    })
    error_message = "Each subnet must have its own Elastic IP."
  }
}

run "balances_a_network_load_balancer_across_the_zones_by_default" {
  command = plan

  variables {
    type = "network"
    http = null
  }

  assert {
    condition     = aws_lb.this.enable_cross_zone_load_balancing
    error_message = "Every entry point must reach the tasks of every zone, so that a zone without a task does not fail."
  }
}

run "keeps_the_traffic_in_each_zone_only_on_request" {
  command = plan

  variables {
    type       = "network"
    http       = null
    cross_zone = false
  }

  assert {
    condition     = !aws_lb.this.enable_cross_zone_load_balancing
    error_message = "Each entry point must reach only the tasks of its zone when cross_zone is false."
  }
}

# Even off, the other two logs would plan a change in a load balancer whose state has none of them.
run "declares_only_the_access_logs_of_a_network_load_balancer" {
  command = plan

  variables {
    type = "network"
    http = null
  }

  assert {
    condition     = length(aws_lb.this.access_logs) == 1 && !aws_lb.this.access_logs[0].enabled
    error_message = "The access logs must be declared, and off by default."
  }

  assert {
    condition     = length(aws_lb.this.connection_logs) == 0 && length(aws_lb.this.health_check_logs) == 0
    error_message = "The logs that only an Application Load Balancer has must not be declared."
  }
}

run "sends_the_access_logs_of_a_network_load_balancer" {
  command = plan

  variables {
    type = "network"
    http = null
    logs = { bucket = "main-logs", prefix = "main" }
  }

  assert {
    condition = (
      aws_lb.this.access_logs[0].enabled &&
      aws_lb.this.access_logs[0].bucket == "main-logs" &&
      aws_lb.this.access_logs[0].prefix == "main"
    )
    error_message = "The access logs must go to the given bucket, under the given prefix."
  }
}

run "null_takes_the_defaults" {
  command = plan

  variables {
    internal            = null
    deletion_protection = null
    https               = { certificate_arn = "arn:aws:acm:ca-central-1:123456789012:certificate/12345678-1234-1234-1234-123456789012", ssl_policy = null, port = null }
    http                = { port = null, redirect_to_https = null }
    addresses           = null
    logs                = { bucket = "main-logs", access = null, connection = null, health_check = null }
    tags                = null
    web_acl             = { arn = "arn:aws:wafv2:ca-central-1:123456789012:regional/webacl/portal/11111111-1111-1111-1111-111111111111", fail_open = null }
  }

  assert {
    condition     = aws_lb.this.internal && aws_lb.this.enable_deletion_protection
    error_message = "A null must not make the load balancer public or let it be deleted."
  }

  assert {
    condition     = aws_lb_listener.http[0].port == 80 && aws_lb_listener.https[0].port == 443
    error_message = "A null port must be the one of the protocol."
  }

  assert {
    condition     = one(aws_lb_listener.http[0].default_action).type == "redirect"
    error_message = "A null must not let plain HTTP reach a service."
  }

  assert {
    condition     = aws_lb_listener.https[0].ssl_policy == "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
    error_message = "A null must not bring the security policy of 2016."
  }

  assert {
    condition = (
      aws_lb.this.access_logs[0].enabled &&
      !aws_lb.this.connection_logs[0].enabled &&
      !aws_lb.this.health_check_logs[0].enabled
    )
    error_message = "A null must leave only the access logs on."
  }

  assert {
    condition     = length(aws_lb.this.tags) == 0
    error_message = "A null must add no tag."
  }

  assert {
    condition     = !aws_lb.this.enable_waf_fail_open
    error_message = "A null must not let a request through without the WAF."
  }
}

run "tags_everything_but_the_rules_of_the_security_group" {
  command = plan

  variables {
    https = { certificate_arn = "arn:aws:acm:ca-central-1:123456789012:certificate/12345678-1234-1234-1234-123456789012" }
    security_group = {
      vpc_id        = "vpc-main"
      ingress_rules = { all = { ip_protocol = "-1", cidr_ipv4 = "10.0.0.0/16" } }
      egress_rules  = { all = { ip_protocol = "-1", cidr_ipv4 = "10.0.0.0/16" } }
    }
    tags = { team = "platform" }
  }

  assert {
    condition     = aws_lb.this.tags == tomap({ team = "platform" })
    error_message = "The load balancer must have the given tags."
  }

  assert {
    condition = (
      aws_lb_listener.http[0].tags == tomap({ team = "platform" }) &&
      aws_lb_listener.https[0].tags == tomap({ team = "platform" })
    )
    error_message = "Both listeners must have the given tags."
  }

  assert {
    condition = (
      aws_security_group.this[0].tags == tomap({ team = "platform" }) &&
      aws_vpc_security_group_ingress_rule.this["all"].tags == null &&
      aws_vpc_security_group_egress_rule.this["all"].tags == null
    )
    error_message = "The security group must have only the given tags, and its rules must have none."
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

  assert {
    condition     = output.https_listener_arn == null && output.security_group_id == null
    error_message = "The outputs must be null when the module creates neither an HTTPS listener nor a security group."
  }
}

run "identifies_the_https_listener_and_the_security_group_in_the_outputs" {
  command = plan

  variables {
    https          = { certificate_arn = "arn:aws:acm:ca-central-1:123456789012:certificate/12345678-1234-1234-1234-123456789012" }
    http           = null
    security_group = { vpc_id = "vpc-main", ingress_rules = {} }
  }

  override_resource {
    target          = aws_lb_listener.https
    override_during = plan
    values = {
      arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/0467ef3c8400ae65"
    }
  }

  override_resource {
    target          = aws_security_group.this
    override_during = plan
    values          = { id = "sg-created" }
  }

  assert {
    condition = (
      output.https_listener_arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/main/50dc6c495c0c9188/0467ef3c8400ae65" &&
      output.security_group_id == "sg-created"
    )
    error_message = "The outputs must have the listener and the group that a service needs."
  }

  assert {
    condition     = output.http_listener_arn == null
    error_message = "The output must be null when the module creates no HTTP listener."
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

run "rejects_a_certificate_of_another_service" {
  command = plan

  variables {
    https = { certificate_arn = "arn:aws:acm-pca:ca-central-1:123456789012:certificate-authority/12345678-1234-1234-1234-123456789012" }
  }

  expect_failures = [var.https]
}

run "rejects_an_ingress_rule_without_a_source" {
  command = plan

  variables {
    security_group = {
      vpc_id        = "vpc-main"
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
      ingress_rules = { https = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "10.0.0.0/16", referenced_security_group_id = "sg-jobs" } }
    }
  }

  expect_failures = [var.security_group]
}

run "rejects_an_egress_rule_without_a_destination" {
  command = plan

  variables {
    security_group = {
      vpc_id        = "vpc-main"
      ingress_rules = {}
      egress_rules  = { https = { ip_protocol = "tcp", from_port = 443, to_port = 443 } }
    }
  }

  expect_failures = [var.security_group]
}

run "rejects_an_egress_rule_with_two_destinations" {
  command = plan

  variables {
    security_group = {
      vpc_id        = "vpc-main"
      ingress_rules = {}
      egress_rules  = { https = { ip_protocol = "tcp", from_port = 443, to_port = 443, cidr_ipv4 = "10.0.0.0/16", referenced_security_group_id = "sg-orders" } }
    }
  }

  expect_failures = [var.security_group]
}

run "rejects_a_fixed_address_without_an_address" {
  command = plan

  variables {
    type      = "network"
    http      = null
    addresses = { subnet-a = {} }
  }

  expect_failures = [var.addresses]
}

run "rejects_a_fixed_address_with_two_addresses" {
  command = plan

  variables {
    type      = "network"
    http      = null
    addresses = { subnet-a = { allocation_id = "eipalloc-a", private_ipv4_address = "10.0.0.10" } }
  }

  expect_failures = [var.addresses]
}

run "rejects_a_fixed_address_in_a_subnet_of_another_load_balancer" {
  command = plan

  variables {
    type      = "network"
    http      = null
    addresses = { subnet-c = { private_ipv4_address = "10.0.32.10" } }
  }

  expect_failures = [var.addresses]
}

run "rejects_a_fixed_address_of_an_application_load_balancer" {
  command = plan

  variables {
    addresses = { subnet-a = { private_ipv4_address = "10.0.0.10" } }
  }

  expect_failures = [var.addresses]
}

run "rejects_cross_zone_in_an_application_load_balancer" {
  command = plan

  variables {
    cross_zone = false
  }

  expect_failures = [var.cross_zone]
}

run "rejects_an_https_listener_in_a_network_load_balancer" {
  command = plan

  variables {
    type  = "network"
    https = { certificate_arn = "arn:aws:acm:ca-central-1:123456789012:certificate/12345678-1234-1234-1234-123456789012" }
    http  = null
  }

  expect_failures = [var.https]
}

run "rejects_an_http_listener_in_a_network_load_balancer" {
  command = plan

  variables {
    type = "network"
    http = { redirect_to_https = false }
  }

  expect_failures = [var.http]
}

run "rejects_an_idle_timeout_in_a_network_load_balancer" {
  command = plan

  variables {
    type         = "network"
    http         = null
    idle_timeout = 60
  }

  expect_failures = [var.idle_timeout]
}

run "rejects_connection_logs_in_a_network_load_balancer" {
  command = plan

  variables {
    type = "network"
    http = null
    logs = { bucket = "main-logs", connection = true }
  }

  expect_failures = [var.logs]
}

run "rejects_health_check_logs_in_a_network_load_balancer" {
  command = plan

  variables {
    type = "network"
    http = null
    logs = { bucket = "main-logs", health_check = true }
  }

  expect_failures = [var.logs]
}

run "rejects_a_network_load_balancer_without_a_security_group" {
  command = plan

  variables {
    type               = "network"
    http               = null
    security_group_ids = []
  }

  expect_failures = [var.security_group_ids]
}

run "rejects_a_web_acl_in_a_network_load_balancer" {
  command = plan

  variables {
    type    = "network"
    http    = null
    web_acl = { arn = "arn:aws:wafv2:ca-central-1:123456789012:regional/webacl/portal/11111111-1111-1111-1111-111111111111" }
  }

  expect_failures = [var.web_acl]
}

# The web ACL of a CloudFront distribution, which only exists in us-east-1.
run "rejects_a_web_acl_with_the_cloudfront_scope" {
  command = plan

  variables {
    web_acl = { arn = "arn:aws:wafv2:us-east-1:123456789012:global/webacl/portal/11111111-1111-1111-1111-111111111111" }
  }

  expect_failures = [var.web_acl]
}
