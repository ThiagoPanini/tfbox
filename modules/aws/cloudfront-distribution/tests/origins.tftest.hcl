mock_provider "aws" {}

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
    api  = { http = { host = "api.example.com" } }
  }
  default_behavior = { origin = "site" }
}

run "identifies_each_origin_by_its_key" {
  command = plan

  # A function of the caller picks an origin by this ID.
  assert {
    condition = toset([for origin in aws_cloudfront_distribution.this.origin : "${origin.origin_id} ${origin.domain_name}"]) == toset([
      "api api.example.com",
      "site example-site.s3.ca-central-1.amazonaws.com",
    ])
    error_message = "Each origin must have its key in origins as its ID."
  }

  assert {
    condition     = keys(aws_cloudfront_origin_access_control.this) == ["site"]
    error_message = "Only a bucket is read with signed requests."
  }

  assert {
    condition     = keys(output.s3_bucket_policies) == ["site"]
    error_message = "Only a bucket needs a policy."
  }
}

run "reaches_an_https_origin_over_tls_only" {
  command = plan

  assert {
    condition = (
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_origin_config[0].origin_protocol_policy == "https-only" &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_origin_config[0].origin_ssl_protocols == toset(["TLSv1.2"]) &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_origin_config[0].https_port == 443 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_origin_config[0].origin_read_timeout == 30 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_origin_config[0].origin_keepalive_timeout == 5
    )
    error_message = "The server must be reached over HTTPS on port 443, with TLS 1.2, 30 seconds to answer and 5 seconds of keep-alive."
  }

  assert {
    condition = alltrue([
      for origin in aws_cloudfront_distribution.this.origin :
      origin.connection_attempts == 3 && origin.connection_timeout == 10
    ])
    error_message = "Each origin must be tried 3 times, with 10 seconds to connect."
  }

  # What is never written: the plan would not empty it again.
  assert {
    condition = alltrue([
      for origin in aws_cloudfront_distribution.this.origin :
      length(origin.s3_origin_config) == 0 && length(origin.origin_shield) == 0
    ])
    error_message = "No origin must have an empty S3 configuration or a disabled Origin Shield."
  }

  assert {
    condition     = length(one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "site"]).custom_origin_config) == 0
    error_message = "A bucket is not a custom origin."
  }
}

run "takes_the_settings_of_an_https_origin" {
  command = plan

  variables {
    origins = {
      site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
      api = {
        http                          = { host = "api.example.com" }
        path                          = "/v1"
        port                          = 8443
        headers                       = { X-Origin-Verify = "secret" }
        timeout_in_seconds            = 60
        keepalive_timeout_in_seconds  = 20
        total_timeout_in_seconds      = 90
        connection_attempts           = 1
        connection_timeout_in_seconds = 4
        shield_region                 = "us-east-1"
      }
    }
  }

  assert {
    condition = (
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_origin_config[0].https_port == 8443 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_origin_config[0].origin_read_timeout == 60 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_origin_config[0].origin_keepalive_timeout == 20
    )
    error_message = "The port and the timeouts of the origin must be the given ones."
  }

  assert {
    condition = (
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).origin_path == "/v1" &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).response_completion_timeout == 90 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).connection_attempts == 1 &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).connection_timeout == 4
    )
    error_message = "The folder, the total timeout and the connection settings must be the given ones."
  }

  assert {
    condition = [
      for header in one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_header : "${header.name}: ${header.value}"
    ] == ["X-Origin-Verify: secret"]
    error_message = "The origin must receive the headers of headers."
  }

  assert {
    condition = [
      for shield in one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).origin_shield : "${shield.enabled} ${shield.origin_shield_region}"
    ] == ["true us-east-1"]
    error_message = "shield_region must turn Origin Shield on in that region."
  }
}

run "reaches_an_http_origin_over_http" {
  command = plan

  variables {
    origins = {
      site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
      api  = { http = { host = "api.example.com" }, protocol = "http" }
    }
  }

  assert {
    condition = (
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_origin_config[0].origin_protocol_policy == "http-only" &&
      one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_origin_config[0].http_port == 80
    )
    error_message = "protocol = \"http\" must reach the server over HTTP, on port 80."
  }
}

run "an_origin_with_a_space_in_its_key" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, "with space" = { http = { host = "api.example.com" } } }
  }

  expect_failures = [var.origins]
}

run "a_key_of_19_characters" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api123456789b12345a = { http = { host = "api.example.com" } } }
  }

  expect_failures = [var.origins]
}

run "an_origin_of_two_types" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" }, http = { host = "api.example.com" } } }
  }

  expect_failures = [var.origins]
}

# AWS would take it for a bucket.
run "an_origin_without_a_type" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { path = "/v1" } }
  }

  expect_failures = [var.origins]
}

run "a_bucket_without_its_ARN" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { s3 = { arn = "example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } } }
  }

  expect_failures = [var.origins]
}

run "the_website_endpoint_of_a_bucket" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3-website.ca-central-1.amazonaws.com" } } }
  }

  expect_failures = [var.origins]
}

run "a_host_with_a_scheme" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "https://api.example.com" } } }
  }

  expect_failures = [var.origins]
}

run "an_origin_path_that_ends_with_a_slash" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, path = "/v1/" } }
  }

  expect_failures = [var.origins]
}

run "an_unknown_protocol" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, protocol = "tcp" } }
  }

  expect_failures = [var.origins]
}

run "a_reserved_port" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, port = 8 } }
  }

  expect_failures = [var.origins]
}

run "a_port_above_65535" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, port = 65536 } }
  }

  expect_failures = [var.origins]
}

# CloudFront would ignore it.
run "a_port_of_a_bucket" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" }, port = 443 }, api = { http = { host = "api.example.com" } } }
  }

  expect_failures = [var.origins]
}

run "a_timeout_of_0_seconds" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, timeout_in_seconds = 0 } }
  }

  expect_failures = [var.origins]
}

run "a_timeout_of_121_seconds" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, timeout_in_seconds = 121 } }
  }

  expect_failures = [var.origins]
}

run "a_keepalive_of_0_seconds" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, keepalive_timeout_in_seconds = 0 } }
  }

  expect_failures = [var.origins]
}

run "a_keepalive_of_301_seconds" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, keepalive_timeout_in_seconds = 301 } }
  }

  expect_failures = [var.origins]
}

run "a_total_timeout_shorter_than_the_timeout" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, total_timeout_in_seconds = 29 } }
  }

  expect_failures = [var.origins]
}

run "four_connection_attempts" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, connection_attempts = 4 } }
  }

  expect_failures = [var.origins]
}

run "a_connection_timeout_of_0_seconds" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, connection_timeout_in_seconds = 0 } }
  }

  expect_failures = [var.origins]
}

run "a_connection_timeout_of_11_seconds" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, connection_timeout_in_seconds = 11 } }
  }

  expect_failures = [var.origins]
}

run "a_header_that_CloudFront_keeps" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, headers = { Host = "example.com" } } }
  }

  expect_failures = [var.origins]
}

run "a_shield_outside_a_region" {
  command = plan

  variables {
    origins = { site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }, api = { http = { host = "api.example.com" }, shield_region = "us-east" } }
  }

  expect_failures = [var.origins]
}

run "takes_forward_host_false_on_a_server_over_https" {
  command = plan

  variables {
    origins = {
      site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
      api  = { http = { host = "api.example.com" }, forward_host = false }
    }
  }

  # Only a load balancer over HTTPS has to take the Host of the visitor.
  assert {
    condition     = one([for origin in aws_cloudfront_distribution.this.origin : origin if origin.origin_id == "api"]).custom_origin_config[0].origin_protocol_policy == "https-only"
    error_message = "A server keeps its own domain name as Host, over HTTPS."
  }
}
