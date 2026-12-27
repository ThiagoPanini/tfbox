mock_provider "aws" {
  override_during = plan

  mock_resource "aws_cloudfront_vpc_origin" {
    defaults = {
      id = "vo_example"
    }
  }
}

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
    app = {
      load_balancer = {
        arn      = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef"
        dns_name = "internal-example-1234567890.ca-central-1.elb.amazonaws.com"
      }
    }
  }
  default_behavior = { origin = "site" }
  behaviors        = [{ path = "/app/*", origin = "app" }]
  # Over HTTPS, a load balancer needs a domain that its certificate covers.
  aliases     = ["example.com"]
  certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
}

# Left out of the real apply because of the time: with a load balancer origin, each apply of the module would
# take more than 20 minutes.
run "reaches_a_load_balancer_over_https_through_a_vpc_origin_of_its_own" {
  command = plan

  assert {
    condition = (
      one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).arn == "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef" &&
      one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).origin_protocol_policy == "https-only" &&
      one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).https_port == 443 &&
      one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).http_port == 80 &&
      one(one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).origin_ssl_protocols).items == toset(["TLSv1.2"]) &&
      one(one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).origin_ssl_protocols).quantity == 1
    )
    error_message = "The VPC origin must reach the load balancer over HTTPS on port 443, with TLS 1.2."
  }

  assert {
    condition     = aws_cloudfront_vpc_origin.this["app"].timeouts.create == "30m"
    error_message = "The apply must wait 30 minutes for the VPC origin, twice what the provider waits by default."
  }

  assert {
    condition = (
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).domain_name == "internal-example-1234567890.ca-central-1.elb.amazonaws.com" &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).vpc_origin_config[0].vpc_origin_id == aws_cloudfront_vpc_origin.this["app"].id
    )
    error_message = "The origin must take the name of the load balancer and go through the VPC origin."
  }

  assert {
    condition = (
      length(one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).custom_origin_config) == 0 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).vpc_origin_config[0].origin_read_timeout == 30 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).vpc_origin_config[0].origin_keepalive_timeout == 5
    )
    error_message = "A load balancer is no custom origin, and takes 30 seconds to answer and 5 seconds of keep-alive."
  }

  assert {
    condition     = keys(aws_cloudfront_origin_access_control.this) == ["site"] && keys(output.s3_bucket_policies) == ["site"]
    error_message = "A load balancer takes no signed requests and no bucket policy."
  }
}

run "reaches_a_load_balancer_without_a_certificate_over_http" {
  command = plan

  variables {
    origins = {
      site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
      app = {
        load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }
        protocol      = "http"
      }
    }
    aliases     = []
    certificate = null
  }

  assert {
    condition = (
      one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).origin_protocol_policy == "http-only" &&
      one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).http_port == 80 &&
      one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).https_port == 443
    )
    error_message = "protocol = \"http\" must reach the load balancer over HTTP, on port 80."
  }
}

# The port of the VPC origin is the one of the listener of the protocol in use.
run "takes_the_port_of_the_listener_of_the_load_balancer" {
  command = plan

  variables {
    origins = {
      site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
      app = {
        load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }
        port          = 8443
      }
      plain = {
        load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/net/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }
        protocol      = "http"
        port          = 8080
      }
    }
    behaviors = [{ path = "/app/*", origin = "app" }, { path = "/plain/*", origin = "plain" }]
  }

  override_resource {
    target          = aws_cloudfront_vpc_origin.this["app"]
    override_during = plan
    values          = { id = "vo_app" }
  }

  override_resource {
    target          = aws_cloudfront_vpc_origin.this["plain"]
    override_during = plan
    values          = { id = "vo_plain" }
  }

  assert {
    condition = (
      one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).https_port == 8443 &&
      one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).http_port == 80 &&
      one(aws_cloudfront_vpc_origin.this["plain"].vpc_origin_endpoint_config).http_port == 8080 &&
      one(aws_cloudfront_vpc_origin.this["plain"].vpc_origin_endpoint_config).https_port == 443
    )
    error_message = "port must be the one of HTTPS by default, and of HTTP with protocol = \"http\"."
  }

  # Each load balancer origin has a VPC origin of its own.
  assert {
    condition = toset([for origin in aws_cloudfront_distribution.this.origin : "${origin.origin_id} ${one(origin.vpc_origin_config[*].vpc_origin_id)}" if length(origin.vpc_origin_config) > 0]) == toset([
      "app vo_app",
      "plain vo_plain",
    ])
    error_message = "Each load balancer origin must go through its own VPC origin."
  }
}

# The certificate of a load balancer covers the domain of the visitor, so it receives the Host that they asked for.
# Managed policies: CachingDisabled 4135ea2d, AllViewer 216adef6, AllViewerExceptHostHeader b689b0a8, CachingOptimized
# 658327ea, HostHeaderOnly bf0718e1 and UseOriginCacheControlHeaders-QueryStrings 4cc15a8a.
run "sends_a_load_balancer_the_whole_request_with_the_host_and_caches_nothing" {
  command = plan

  assert {
    condition = (
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad" &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].origin_request_policy_id == "216adef6-5c7f-47e4-b989-5492eafa07d3" &&
      length(aws_cloudfront_distribution.this.ordered_cache_behavior[0].allowed_methods) == 7
    )
    error_message = "A load balancer must not be cached, and must receive all seven methods and the whole request, Host included."
  }
}

run "keeps_the_host_from_a_load_balancer_over_http_when_asked" {
  command = plan

  variables {
    origins = {
      site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
      app = {
        load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }
        protocol      = "http"
        forward_host  = false
      }
    }
  }

  assert {
    condition     = aws_cloudfront_distribution.this.ordered_cache_behavior[0].origin_request_policy_id == "b689b0a8-53d0-40ab-baf2-68738e2966ac"
    error_message = "With forward_host = false, the load balancer must receive everything but the Host."
  }
}

run "caches_a_load_balancer_only_when_asked" {
  command = plan

  variables {
    behaviors = [
      { path = "/app/static/*", origin = "app", cache = "optimized" },
      { path = "/app/*", origin = "app", cache = "origin" },
    ]
  }

  assert {
    condition = [
      for behavior in aws_cloudfront_distribution.this.ordered_cache_behavior : "${behavior.cache_policy_id} ${behavior.origin_request_policy_id}"
      ] == [
      "658327ea-f89d-4fab-a63d-7e88639e58f6 bf0718e1-ba1e-49d1-88b1-f726733018ae",
      "4cc15a8a-d715-48a4-82b8-cc0b614638fe 216adef6-5c7f-47e4-b989-5492eafa07d3",
    ]
    error_message = "cache = \"optimized\" must send a load balancer only the Host, and cache = \"origin\" must obey its Cache-Control and send it everything."
  }
}

# AWS refuses to change a VPC origin in use, so what it points to is part of its name: another one is created before
# the old one goes (tests/plans.py). Each hash is what sha256sum gives for the settings as compact JSON.
run "gives_another_hash_to_the_vpc_origin_for_another_load_balancer_port_or_protocol" {
  command = plan

  variables {
    origins = {
      site  = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
      app   = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" } }
      port  = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }, port = 8443 }
      plain = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }, protocol = "http" }
      other = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/other/0123456789abcdef", dns_name = "internal-other.ca-central-1.elb.amazonaws.com" } }
    }
  }

  assert {
    condition = { for key, origin in aws_cloudfront_vpc_origin.this : key => one(origin.vpc_origin_endpoint_config).name } == {
      app   = "example-app-5ae5"
      port  = "example-port-16ff"
      plain = "example-plain-9796"
      other = "example-other-6859"
    }
    error_message = "Each load balancer, port and protocol must give another hash."
  }
}

run "takes_the_settings_of_a_load_balancer_origin_without_touching_the_vpc_origin" {
  command = plan

  variables {
    origins = {
      site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
      app = {
        load_balancer                 = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }
        path                          = "/v1"
        headers                       = { X-Origin-Verify = "secret" }
        timeout_in_seconds            = 60
        keepalive_timeout_in_seconds  = 20
        total_timeout_in_seconds      = 90
        connection_attempts           = 1
        connection_timeout_in_seconds = 4
        shield_region                 = "ca-central-1"
      }
    }
  }

  assert {
    condition     = one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).name == "example-app-5ae5"
    error_message = "A header or a timeout must not give the VPC origin another name, which would replace it."
  }

  assert {
    condition = (
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).vpc_origin_config[0].origin_read_timeout == 60 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).vpc_origin_config[0].origin_keepalive_timeout == 20 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).response_completion_timeout == 90 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).connection_attempts == 1 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).connection_timeout == 4 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).origin_path == "/v1"
    )
    error_message = "The timeouts, attempts and folder of the origin must be the given ones."
  }

  assert {
    condition = [
      for header in one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).custom_header : "${header.name}: ${header.value}"
      ] == ["X-Origin-Verify: secret"] && [
      for shield in one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "app"]).origin_shield : "${shield.enabled} ${shield.origin_shield_region}"
    ] == ["true ca-central-1"]
    error_message = "A load balancer origin must receive the headers and the Origin Shield of its item."
  }
}

run "passes_the_tags_to_the_vpc_origin" {
  command = plan

  variables {
    tags = { Name = "portal", team = "web" }
  }

  assert {
    condition     = aws_cloudfront_vpc_origin.this["app"].tags == tomap({ Name = "portal", team = "web" })
    error_message = "The VPC origin must take the tags as they are."
  }
}

# The attributes that origins does not know are dropped, so the outputs of the module load-balancer go in whole.
run "takes_the_outputs_of_the_load_balancer_module_whole" {
  command = plan

  variables {
    origins = {
      site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
      app = {
        load_balancer = {
          arn                = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef"
          arn_suffix         = "app/example/0123456789abcdef"
          name               = "example"
          dns_name           = "internal-example.ca-central-1.elb.amazonaws.com"
          zone_id            = "Z1EXAMPLE"
          vpc_id             = "vpc-0123456789abcdef0"
          security_group_id  = "sg-0123456789abcdef0"
          https_listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/example/0123456789abcdef/0123456789abcdef"
          http_listener_arn  = null
        }
      }
    }
  }

  assert {
    condition     = one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).name == "example-app-5ae5"
    error_message = "The VPC origin must be the one of the arn of the load balancer."
  }
}

# Whoever passes on the variables of their own module sends null for what they did not set.
run "takes_a_null_of_a_load_balancer_origin_for_the_default" {
  command = plan

  variables {
    origins = {
      site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
      app = {
        load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }
        protocol      = null
        port          = null
        forward_host  = null
        headers       = null
      }
    }
  }

  assert {
    condition = (
      one(aws_cloudfront_vpc_origin.this["app"].vpc_origin_endpoint_config).name == "example-app-5ae5" &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].origin_request_policy_id == "216adef6-5c7f-47e4-b989-5492eafa07d3"
    )
    error_message = "A null must fall back to HTTPS on port 443, with the Host of the visitor."
  }
}

run "an_origin_of_two_types_with_a_load_balancer" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, app = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }, http = { host = "api.example.com" }, protocol = "http" } }
  }

  expect_failures = [var.origins]
}

run "a_target_group_in_the_place_of_a_load_balancer" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, app = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:targetgroup/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }, protocol = "http" } }
  }

  expect_failures = [var.origins]
}

# A VPC origin takes an Application or a Network Load Balancer.
run "a_load_balancer_that_CloudFront_cannot_reach" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, app = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/gwy/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }, protocol = "http" } }
  }

  expect_failures = [var.origins]
}

run "a_load_balancer_with_a_scheme_in_its_name" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, app = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "http://internal-example.ca-central-1.elb.amazonaws.com" }, protocol = "http" } }
  }

  expect_failures = [var.origins]
}

run "a_load_balancer_with_a_port_in_its_name" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, app = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com:443" }, protocol = "http" } }
  }

  expect_failures = [var.origins]
}

run "a_load_balancer_with_a_path_in_its_name" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, app = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com/health" }, protocol = "http" } }
  }

  expect_failures = [var.origins]
}

run "a_load_balancer_over_https_without_the_host" {
  command = plan

  variables {
    origins     = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, app = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }, forward_host = false } }
    aliases     = ["example.com"]
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.origins]
}

run "default_behavior_the_cache_of_a_load_balancer_without_the_host" {
  command = plan

  variables {
    origins          = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, app = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }, protocol = "http", forward_host = false } }
    default_behavior = { origin = "app", cache = "origin" }
  }

  expect_failures = [var.default_behavior]
}

run "behaviors_the_cache_of_a_load_balancer_without_the_host" {
  command = plan

  variables {
    origins   = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, app = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" }, protocol = "http", forward_host = false } }
    behaviors = [{ path = "/app/*", origin = "app", cache = "origin" }]
  }

  expect_failures = [var.behaviors]
}

# CloudFront sends the Host that the visitor asked for to the load balancer, and no certificate covers cloudfront.net.
run "a_load_balancer_over_https_without_an_alias" {
  command = plan

  variables {
    aliases     = []
    certificate = null
    origins     = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, app = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" } } }
  }

  expect_failures = [var.aliases]
}
