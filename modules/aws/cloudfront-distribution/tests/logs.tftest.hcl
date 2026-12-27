mock_provider "aws" {
  override_during = plan

  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      arn = "arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE"
    }
  }

  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/cloudfront/example"
    }
  }

  mock_resource "aws_cloudwatch_log_delivery_destination" {
    defaults = {
      arn = "arn:aws:logs:us-east-1:123456789012:delivery-destination:example-access-logs"
    }
  }
}

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
  }
  default_behavior = { origin = "site" }
}

# CloudFront only delivers its logs through us-east-1, whatever the region of the provider.
run "keeps_an_access_log_in_us_east_1_for_30_days_by_default" {
  command = plan

  assert {
    condition = (
      aws_cloudwatch_log_group.access[0].name == "/aws/cloudfront/example" &&
      aws_cloudwatch_log_group.access[0].retention_in_days == 30 &&
      aws_cloudwatch_log_group.access[0].kms_key_id == null &&
      output.access_log_group_name == "/aws/cloudfront/example"
    )
    error_message = "The access log must be on, kept for 30 days in /aws/cloudfront/<name>, which the module returns."
  }

  assert {
    condition = (
      aws_cloudwatch_log_delivery_source.access[0].log_type == "ACCESS_LOGS" &&
      aws_cloudwatch_log_delivery_source.access[0].resource_arn == "arn:aws:cloudfront::123456789012:distribution/E2EXAMPLE" &&
      aws_cloudwatch_log_delivery_destination.access[0].output_format == "json" &&
      aws_cloudwatch_log_delivery_destination.access[0].delivery_destination_configuration[0].destination_resource_arn == "arn:aws:logs:us-east-1:123456789012:log-group:/aws/cloudfront/example" &&
      aws_cloudwatch_log_delivery.access[0].delivery_source_name == "example-access-logs" &&
      aws_cloudwatch_log_delivery.access[0].delivery_destination_arn == "arn:aws:logs:us-east-1:123456789012:delivery-destination:example-access-logs"
    )
    error_message = "The log of the distribution must go to the log group, as JSON."
  }

  assert {
    condition = alltrue([
      for region in [
        aws_cloudwatch_log_group.access[0].region,
        aws_cloudwatch_log_delivery_source.access[0].region,
        aws_cloudwatch_log_delivery_destination.access[0].region,
        aws_cloudwatch_log_delivery.access[0].region,
      ] : region == "us-east-1"
    ])
    error_message = "Every resource of the log must be in us-east-1."
  }

  # 18 fields: who asked for what and what came of it, without the query string and the cookies, which carry tokens, nor
  # the Referer, which carries the query string of the page before.
  assert {
    condition = aws_cloudwatch_log_delivery.access[0].record_fields == tolist([
      "timestamp(ms)", "c-ip", "c-country", "cs-method", "x-host-header", "cs-uri-stem", "cache-behavior-path-pattern",
      "sc-status", "sc-bytes", "cs-bytes", "time-taken", "x-edge-location", "x-edge-result-type",
      "x-edge-detailed-result-type", "x-edge-request-id", "cs-protocol", "ssl-protocol", "cs(User-Agent)",
    ])
    error_message = "The log must have these fields, and neither the query string, the cookies nor the Referer."
  }
}

run "takes_the_retention_the_key_and_the_fields" {
  command = plan

  variables {
    access_logs = {
      retention_in_days = 0
      kms_key_arn       = "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
      fields            = ["timestamp(ms)", "sc-status"]
    }
  }

  # Out of the real apply for being a security boundary: the test role reaches no KMS key.
  assert {
    condition     = aws_cloudwatch_log_group.access[0].kms_key_id == "arn:aws:kms:us-east-1:123456789012:key/00000000-0000-0000-0000-000000000000"
    error_message = "The log group must be encrypted with kms_key_arn."
  }

  assert {
    condition = (
      aws_cloudwatch_log_group.access[0].retention_in_days == 0 &&
      aws_cloudwatch_log_delivery.access[0].record_fields == tolist(["timestamp(ms)", "sc-status"])
    )
    error_message = "retention_in_days = 0 must keep the logs forever, and fields must replace the list of the module."
  }
}

run "writes_no_log_when_it_is_off" {
  command = plan

  variables {
    access_logs = { enabled = false }
  }

  assert {
    condition = (
      length(aws_cloudwatch_log_group.access) == 0 &&
      length(aws_cloudwatch_log_delivery_source.access) == 0 &&
      length(aws_cloudwatch_log_delivery_destination.access) == 0 &&
      length(aws_cloudwatch_log_delivery.access) == 0 &&
      output.access_log_group_name == null
    )
    error_message = "access_logs.enabled = false must create nothing for the log, and return no log group."
  }
}

run "a_retention_of_10_days" {
  command = plan

  variables {
    access_logs = { retention_in_days = 10 }
  }

  expect_failures = [var.access_logs]
}

run "a_key_of_another_region" {
  command = plan

  variables {
    access_logs = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.access_logs]
}

run "a_log_without_fields" {
  command = plan

  variables {
    access_logs = { fields = [] }
  }

  expect_failures = [var.access_logs]
}
