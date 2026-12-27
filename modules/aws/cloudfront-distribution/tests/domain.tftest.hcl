# Left out of the real apply because of the cost: aliases, certificate, zone_ids and redirects.hosts take a
# certificate of a domain that is registered, and AWS takes no self-signed one for a new name.
mock_provider "aws" {
  override_during = plan

  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      id             = "E2EXAMPLE"
      arn            = "arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE"
      domain_name    = "d111111abcdef8.cloudfront.net"
      hosted_zone_id = "Z2FDTNDATAQYW2"
    }
  }
}

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
    api  = { http = { host = "api.example.net" } }
  }
  default_behavior = { origin = "site" }
  behaviors        = [{ path = "/api/*", origin = "api" }]
  certificate      = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
}

run "opens_by_the_domain_with_its_certificate" {
  command = plan

  variables {
    aliases = ["example.com"]
  }

  assert {
    condition     = aws_cloudfront_distribution.this.aliases == toset(["example.com"])
    error_message = "The distribution must answer at the domains of aliases."
  }

  assert {
    condition = (
      !aws_cloudfront_distribution.this.viewer_certificate[0].cloudfront_default_certificate &&
      aws_cloudfront_distribution.this.viewer_certificate[0].acm_certificate_arn == "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" &&
      aws_cloudfront_distribution.this.viewer_certificate[0].ssl_support_method == "sni-only" &&
      aws_cloudfront_distribution.this.viewer_certificate[0].minimum_protocol_version == "TLSv1.2_2025"
    )
    error_message = "The certificate must serve the domains by SNI, with TLS 1.2 at least, the 2025 policy."
  }
}

run "takes_the_oldest_TLS_that_is_asked" {
  command = plan

  variables {
    aliases     = ["example.com"]
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000", minimum_tls_version = "TLSv1.3_2025" }
  }

  assert {
    condition     = aws_cloudfront_distribution.this.viewer_certificate[0].minimum_protocol_version == "TLSv1.3_2025"
    error_message = "The distribution must take the minimum TLS version of the certificate."
  }
}

run "sends_a_domain_that_redirects_to_the_main_one" {
  command = plan

  override_resource {
    target          = aws_cloudfront_function.request["redirects"]
    override_during = plan
    values          = { arn = "arn:aws:cloudfront::123456789012:function/example-redirects" }
  }

  variables {
    aliases   = ["example.com"]
    redirects = { hosts = { "www.example.com" = "example.com", "old.example.org" = "example.com" } }
  }

  assert {
    condition     = aws_cloudfront_distribution.this.aliases == toset(["example.com", "www.example.com", "old.example.org"])
    error_message = "A domain that redirects must be a name of the distribution too, or it would never reach it."
  }

  assert {
    condition = (
      join(",", keys(aws_cloudfront_function.request)) == "redirects" &&
      aws_cloudfront_function.request["redirects"].name == "example-redirects" &&
      strcontains(aws_cloudfront_function.request["redirects"].code, "var HOSTS = {\"old.example.org\":\"example.com\",\"www.example.com\":\"example.com\"};")
    )
    error_message = "The function of the paths that only redirect must send each domain to its destination."
  }

  assert {
    condition = [
      for behavior in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      one([for association in behavior.function_association : "${association.event_type} ${association.function_arn}"])
      ] == [
      "viewer-request arn:aws:cloudfront::123456789012:function/example-redirects",
      "viewer-request arn:aws:cloudfront::123456789012:function/example-redirects",
    ]
    error_message = "Every path must call the function that redirects, or the domain would reach the origin."
  }
}

# A certificate is needed for a domain that only redirects, and the list of aliases may be empty.
run "takes_a_domain_that_only_redirects_without_an_alias" {
  command = plan

  variables {
    redirects = { hosts = { "old.example.org" = "example.com" } }
  }

  assert {
    condition = (
      aws_cloudfront_distribution.this.aliases == toset(["old.example.org"]) &&
      !aws_cloudfront_distribution.this.viewer_certificate[0].cloudfront_default_certificate
    )
    error_message = "The domain that redirects must be the name of the distribution, served with the certificate."
  }
}

run "writes_the_records_of_the_root_and_of_www" {
  command = plan

  variables {
    aliases   = ["example.com"]
    redirects = { hosts = { "www.example.com" = "example.com" } }
    zone_ids  = { "example.com" = "ZEXAMPLE" }
  }

  assert {
    condition = {
      for record in aws_route53_record.this : "${record.name} ${record.type}" => "${record.zone_id} ${one(record.alias).name} ${one(record.alias).zone_id} ${one(record.alias).evaluate_target_health}"
      } == {
      "example.com A"        = "ZEXAMPLE d111111abcdef8.cloudfront.net Z2FDTNDATAQYW2 false"
      "example.com AAAA"     = "ZEXAMPLE d111111abcdef8.cloudfront.net Z2FDTNDATAQYW2 false"
      "www.example.com A"    = "ZEXAMPLE d111111abcdef8.cloudfront.net Z2FDTNDATAQYW2 false"
      "www.example.com AAAA" = "ZEXAMPLE d111111abcdef8.cloudfront.net Z2FDTNDATAQYW2 false"
    }
    error_message = "Every name, and also the one that only redirects, must have an alias record A and AAAA to the distribution."
  }
}

# "app.example.com" sorts before its parent in the map and "shop.example.com" after it: the closest zone wins either way.
run "puts_each_name_in_the_closest_zone" {
  command = plan

  variables {
    aliases  = ["example.com", "app.example.com", "*.app.example.com", "a.shop.example.com", "api.example.com"]
    zone_ids = { "example.com" = "ZPARENT", "app.example.com" = "ZAPP", "shop.example.com" = "ZSHOP", "example.org" = "ZOTHER" }
  }

  assert {
    condition = { for record in aws_route53_record.this : record.name => record.zone_id if record.type == "A" } == {
      "example.com"        = "ZPARENT"
      "api.example.com"    = "ZPARENT"
      "app.example.com"    = "ZAPP"
      "*.app.example.com"  = "ZAPP"
      "a.shop.example.com" = "ZSHOP"
    }
    error_message = "Each name must go to the zone with the longest name that holds it, a wildcard too."
  }

  assert {
    condition     = length(aws_route53_record.this) == 10
    error_message = "Each name must have one A and one AAAA record, and a zone that holds no name none."
  }
}

run "writes_no_aaaa_record_without_ipv6" {
  command = plan

  variables {
    aliases  = ["example.com"]
    zone_ids = { "example.com" = "ZEXAMPLE" }
    ipv6     = false
  }

  assert {
    condition     = [for record in aws_route53_record.this : record.type] == ["A"]
    error_message = "Without IPv6, only the A record must be written."
  }
}

run "writes_no_record_without_zone_ids" {
  command = plan

  variables {
    aliases   = ["example.com"]
    redirects = { hosts = { "www.example.com" = "example.com" } }
  }

  assert {
    condition     = length(aws_route53_record.this) == 0
    error_message = "Without zone_ids, the module must leave the DNS alone."
  }
}

run "an_alias_with_a_capital_letter" {
  command = plan

  variables {
    aliases     = ["Example.com"]
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.aliases]
}

run "an_alias_with_a_scheme" {
  command = plan

  variables {
    aliases     = ["https://example.com"]
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.aliases]
}

run "an_alias_with_a_path" {
  command = plan

  variables {
    aliases     = ["example.com/blog"]
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.aliases]
}

run "an_alias_with_a_final_dot" {
  command = plan

  variables {
    aliases     = ["example.com."]
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.aliases]
}

run "a_certificate_of_another_region" {
  command = plan

  variables {
    aliases     = ["example.com"]
    certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.certificate]
}

run "an_old_version_of_TLS" {
  command = plan

  variables {
    aliases     = ["example.com"]
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000", minimum_tls_version = "TLSv1.2_2019" }
  }

  expect_failures = [var.certificate]
}

run "an_alias_without_a_certificate" {
  command = plan

  variables {
    certificate = null
    aliases     = ["example.com"]
  }

  expect_failures = [var.certificate]
}

run "a_zone_with_a_final_dot" {
  command = plan

  variables {
    zone_ids    = { "example.com." = "Z0000000000000EXAMPLE", "example.com" = "Z0000000000000EXAMPLE" }
    aliases     = ["example.com"]
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.zone_ids]
}

run "a_zone_with_a_capital_letter" {
  command = plan

  variables {
    zone_ids = { "Example.com" = "Z0000000000000EXAMPLE" }
  }

  expect_failures = [var.zone_ids]
}

# "ample.com" does not hold "example.com": a name ends with a dot and the zone.
run "an_alias_outside_the_zones" {
  command = plan

  variables {
    zone_ids    = { "ample.com" = "Z0000000000000EXAMPLE" }
    aliases     = ["example.com"]
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.zone_ids]
}

run "a_domain_that_redirects_outside_the_zones" {
  command = plan

  variables {
    zone_ids    = { "example.com" = "Z0000000000000EXAMPLE" }
    aliases     = ["example.com"]
    certificate = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
    redirects   = { hosts = { "old.example.org" = "example.com" } }
  }

  expect_failures = [var.zone_ids]
}

run "a_domain_that_redirects_without_a_certificate" {
  command = plan

  variables {
    certificate = null
    redirects   = { hosts = { "www.example.com" = "example.com" } }
  }

  expect_failures = [var.certificate]
}
