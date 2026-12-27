mock_provider "aws" {}

# A name of 40 characters and the key of an origin of 18, the most that each one takes.
variables {
  name = "a123456789b123456789c123456789d123456789"
  origins = {
    site123456789b1234 = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
  }
  default_behavior = { origin = "site123456789b1234" }
  response_headers = {}
}

run "starts_every_name_with_the_name_of_the_distribution_and_fits_what_aws_takes" {
  command = plan

  # AWS takes 64 characters for an origin access control and 60 for a delivery source or destination.
  assert {
    condition = (
      aws_cloudfront_origin_access_control.this["site123456789b1234"].name == "a123456789b123456789c123456789d123456789-site123456789b1234" &&
      length(aws_cloudfront_origin_access_control.this["site123456789b1234"].name) <= 64
    )
    error_message = "The origin access control must be <name>-<origin>: ${aws_cloudfront_origin_access_control.this["site123456789b1234"].name}"
  }

  assert {
    condition     = aws_cloudfront_response_headers_policy.this[0].name == "a123456789b123456789c123456789d123456789-headers"
    error_message = "The response headers policy must be <name>-headers."
  }

  assert {
    condition = (
      aws_cloudwatch_log_delivery_source.access[0].name == "a123456789b123456789c123456789d123456789-access-logs" &&
      aws_cloudwatch_log_delivery_destination.access[0].name == "a123456789b123456789c123456789d123456789-access-logs" &&
      length(aws_cloudwatch_log_delivery_source.access[0].name) <= 60
    )
    error_message = "The delivery source and destination must be <name>-access-logs."
  }

  assert {
    condition     = aws_cloudwatch_log_group.access[0].name == "/aws/cloudfront/a123456789b123456789c123456789d123456789"
    error_message = "The log group must be /aws/cloudfront/<name>."
  }

  assert {
    condition     = aws_cloudfront_distribution.this.comment == "a123456789b123456789c123456789d123456789" && length(aws_cloudfront_distribution.this.comment) <= 128
    error_message = "Without a description, the comment of the distribution is its name."
  }
}

# AWS takes 64 characters for a VPC origin. Its name ends in a hash of what it points to, which is what sha256sum
# gives for {"arn":"arn:aws:...","http_port":80,"https_port":443,"protocol":"https-only"}.
run "names_a_vpc_origin_after_what_it_points_to_in_the_64_characters_that_aws_takes" {
  command = plan

  variables {
    origins = {
      lb123456789b123456 = { load_balancer = { arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/example/0123456789abcdef", dns_name = "internal-example.ca-central-1.elb.amazonaws.com" } }
    }
    default_behavior = { origin = "lb123456789b123456" }
    aliases          = ["example.com"]
    certificate      = { arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" }
  }

  assert {
    condition = (
      one(aws_cloudfront_vpc_origin.this["lb123456789b123456"].vpc_origin_endpoint_config).name == "a123456789b123456789c123456789d123456789-lb123456789b123456-5ae5" &&
      length(one(aws_cloudfront_vpc_origin.this["lb123456789b123456"].vpc_origin_endpoint_config).name) == 64
    )
    error_message = "The VPC origin must be <name>-<origin>-<hash>: ${one(aws_cloudfront_vpc_origin.this["lb123456789b123456"].vpc_origin_endpoint_config).name}"
  }
}

# The key of a path has 14 characters at most, and CloudFront takes 64 for the name of a function.
run "fits_the_names_of_the_functions" {
  command = plan

  variables {
    behaviors = [{
      path            = "/abcdefghijklmnop/*"
      origin          = "site123456789b1234"
      pages           = "directory"
      viewer_response = { code = "function handler(event) { return event.response; }" }
    }]
  }

  assert {
    condition = (
      aws_cloudfront_function.request["abcdefghi-d0a3"].name == "a123456789b123456789c123456789d123456789-abcdefghi-d0a3" &&
      aws_cloudfront_function.response["abcdefghi-d0a3"].name == "a123456789b123456789c123456789d123456789-abcdefghi-d0a3-response" &&
      length(aws_cloudfront_function.response["abcdefghi-d0a3"].name) == 64
    )
    error_message = "The functions must be <name>-<key> and <name>-<key>-response."
  }
}

run "a_name_with_a_space" {
  command = plan

  variables {
    name = "with space"
  }

  expect_failures = [var.name]
}

run "a_name_of_41_characters" {
  command = plan

  variables {
    name = "a123456789b123456789c123456789d123456789e"
  }

  expect_failures = [var.name]
}
