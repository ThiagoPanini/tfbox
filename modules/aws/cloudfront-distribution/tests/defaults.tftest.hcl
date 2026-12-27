# A value of the provider is not there in a simulated plan, so what the module does not write stays
# null. The TTLs are computed, and the mock gives them -1 when the module leaves them out.
mock_provider "aws" {
  override_during = plan

  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      id             = "E2EXAMPLE"
      arn            = "arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE"
      domain_name    = "d111111abcdef8.cloudfront.net"
      hosted_zone_id = "Z2FDTNDATAQYW2"
      default_cache_behavior = {
        default_ttl = -1
        max_ttl     = -1
      }
      ordered_cache_behavior = {
        default_ttl = -1
        max_ttl     = -1
      }
    }
  }
}

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
    api  = { http = { host = "api.example.com" } }
  }
  default_behavior = { origin = "site" }
  behaviors        = [{ path = "/api/*", origin = "api" }]
}

run "serves_a_private_bucket_over_https_by_default" {
  command = plan

  assert {
    condition = (
      aws_cloudfront_origin_access_control.this["site"].origin_access_control_origin_type == "s3" &&
      aws_cloudfront_origin_access_control.this["site"].signing_behavior == "always" &&
      aws_cloudfront_origin_access_control.this["site"].signing_protocol == "sigv4"
    )
    error_message = "The distribution must sign every request to the bucket, which stays private."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.default_cache_behavior[0].viewer_protocol_policy == "redirect-to-https"
    error_message = "A visitor over HTTP must be sent to HTTPS."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.default_root_object == "index.html"
    error_message = "The root of a bucket must answer with index.html, and never with the list of its files."
  }
}

run "has_no_default_root_object_over_a_server" {
  command = plan

  variables {
    default_behavior = { origin = "api" }
    behaviors        = []
  }

  assert {
    condition     = aws_cloudfront_distribution.this.default_root_object == null
    error_message = "A server answers its own root."
  }
}

run "is_on_and_answers_from_every_edge_location_over_the_newest_http_by_default" {
  command = plan

  assert {
    condition = (
      aws_cloudfront_distribution.this.enabled &&
      aws_cloudfront_distribution.this.comment == "example" &&
      aws_cloudfront_distribution.this.price_class == "PriceClass_All" &&
      aws_cloudfront_distribution.this.http_version == "http2and3" &&
      aws_cloudfront_distribution.this.is_ipv6_enabled &&
      aws_cloudfront_distribution.this.wait_for_deployment &&
      length(aws_cloudfront_distribution.this.tags) == 0
    )
    error_message = "The distribution must be on, named in its comment, in every price class, on HTTP/2 and 3 and IPv6, and the apply must wait for it."
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.restrictions[0].geo_restriction[0].restriction_type == "none" &&
      length(aws_cloudfront_distribution.this.restrictions[0].geo_restriction[0].locations) == 0
    )
    error_message = "No country must be restricted, and the empty list must be written, or the provider would keep the countries of before."
  }
}

# Without a certificate of its own, AWS imposes TLSv1, and any other value would come back on every plan.
run "writes_no_tls_setting_and_no_ttl" {
  command = plan

  assert {
    condition = (
      aws_cloudfront_distribution.this.viewer_certificate[0].cloudfront_default_certificate &&
      aws_cloudfront_distribution.this.viewer_certificate[0].minimum_protocol_version == null &&
      aws_cloudfront_distribution.this.viewer_certificate[0].ssl_support_method == null &&
      aws_cloudfront_distribution.this.viewer_certificate[0].acm_certificate_arn == null
    )
    error_message = "With the certificate of CloudFront, the module must write no TLS setting."
  }

  # min_ttl is not computed: it stays null. The other two show the -1 of the mock only when left out.
  assert {
    condition = alltrue([
      for behavior in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      behavior.min_ttl == null && behavior.default_ttl == -1 && behavior.max_ttl == -1
    ])
    error_message = "A path with a cache policy must have no TTL of its own."
  }
}

run "takes_the_settings_of_the_distribution" {
  command = plan

  variables {
    description         = "The site of the portal"
    enabled             = false
    price_class         = "PriceClass_100"
    http_version        = "http2"
    ipv6                = false
    wait_for_deployment = false
    tags                = { Name = "portal", team = "web" }
  }

  assert {
    condition = (
      !aws_cloudfront_distribution.this.enabled &&
      aws_cloudfront_distribution.this.comment == "The site of the portal" &&
      aws_cloudfront_distribution.this.price_class == "PriceClass_100" &&
      aws_cloudfront_distribution.this.http_version == "http2" &&
      !aws_cloudfront_distribution.this.is_ipv6_enabled &&
      !aws_cloudfront_distribution.this.wait_for_deployment &&
      aws_cloudfront_distribution.this.tags == tomap({ Name = "portal", team = "web" })
    )
    error_message = "The distribution must take its settings, and pass the tags as they are."
  }

  assert {
    condition = (
      aws_cloudwatch_log_group.access[0].tags == tomap({ Name = "portal", team = "web" }) &&
      aws_cloudwatch_log_delivery_source.access[0].tags == tomap({ Name = "portal", team = "web" }) &&
      aws_cloudwatch_log_delivery_destination.access[0].tags == tomap({ Name = "portal", team = "web" }) &&
      aws_cloudwatch_log_delivery.access[0].tags == tomap({ Name = "portal", team = "web" })
    )
    error_message = "Every resource that accepts tags must take the ones of tags."
  }
}

# Whoever passes on the variables of their own module sends null for what they did not set.
run "takes_a_null_for_the_default" {
  command = plan

  variables {
    description         = null
    enabled             = null
    behaviors           = null
    aliases             = null
    certificate         = null
    zone_ids            = null
    redirects           = null
    access_logs         = null
    price_class         = null
    http_version        = null
    ipv6                = null
    wait_for_deployment = null
    tags                = null
    errors              = null
    detailed_metrics    = null
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.enabled &&
      aws_cloudfront_distribution.this.comment == "example" &&
      aws_cloudfront_distribution.this.price_class == "PriceClass_All" &&
      aws_cloudfront_distribution.this.http_version == "http2and3" &&
      aws_cloudfront_distribution.this.is_ipv6_enabled &&
      aws_cloudfront_distribution.this.wait_for_deployment &&
      length(aws_cloudfront_distribution.this.tags) == 0 &&
      length(aws_cloudfront_distribution.this.ordered_cache_behavior) == 0 &&
      length(aws_cloudfront_distribution.this.custom_error_response) == 0 &&
      length(aws_cloudfront_monitoring_subscription.this) == 0 &&
      length(aws_cloudfront_distribution.this.aliases) == 0 &&
      aws_cloudfront_distribution.this.viewer_certificate[0].cloudfront_default_certificate &&
      length(aws_route53_record.this) == 0 &&
      length(aws_cloudfront_function.request) == 0 &&
      aws_cloudwatch_log_group.access[0].retention_in_days == 30
    )
    error_message = "A null must fall back to the default of the module, and not to the one of AWS."
  }
}

run "takes_a_null_attribute_for_the_default" {
  command = plan

  variables {
    origins = {
      site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" }, headers = null }
      api  = { http = { host = "api.example.com" }, protocol = null, connection_attempts = null, connection_timeout_in_seconds = null }
    }
    default_behavior = { origin = "site", cache = null, https_only = null, compress = null }
    behaviors        = [{ path = "/api/*", origin = "api", https_only = null, compress = null }]
    access_logs      = { enabled = null, retention_in_days = null }
  }

  assert {
    condition = alltrue([
      for origin in aws_cloudfront_distribution.this.origin :
      origin.connection_attempts == 3 && origin.connection_timeout == 10 && length(origin.custom_header) == 0
    ])
    error_message = "A null attribute of an origin must fall back to its default."
  }

  assert {
    condition = (
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_origin_config[0].origin_protocol_policy == "https-only" &&
      aws_cloudfront_distribution.this.default_cache_behavior[0].viewer_protocol_policy == "redirect-to-https" &&
      aws_cloudfront_distribution.this.default_cache_behavior[0].compress &&
      aws_cloudfront_distribution.this.ordered_cache_behavior[0].compress &&
      aws_cloudwatch_log_group.access[0].retention_in_days == 30
    )
    error_message = "A null attribute of a path or of access_logs must fall back to its default."
  }
}

run "returns_what_a_pipeline_and_a_dns_record_need" {
  command = plan

  assert {
    condition = (
      output.id == "E2EXAMPLE" &&
      output.arn == "arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE" &&
      output.dns_name == "d111111abcdef8.cloudfront.net" &&
      output.zone_id == "Z2FDTNDATAQYW2"
    )
    error_message = "The module must return the ID and the ARN of the distribution, and the address and zone ID of its domain name."
  }
}

run "an_empty_description" {
  command = plan

  variables {
    description = ""
  }

  expect_failures = [var.description]
}

run "a_description_of_129_characters" {
  command = plan

  variables {
    description = "a123456789b123456789c123456789d123456789e123456789f123456789g123456789h123456789i123456789j123456789k123456789l123456789m12345678"
  }

  expect_failures = [var.description]
}

run "an_unknown_price_class" {
  command = plan

  variables {
    price_class = "PriceClass_1"
  }

  expect_failures = [var.price_class]
}

run "an_unknown_HTTP_version" {
  command = plan

  variables {
    http_version = "HTTP2"
  }

  expect_failures = [var.http_version]
}
