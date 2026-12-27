mock_provider "aws" {
  override_during = plan

  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      id = "E2EXAMPLE"
    }
  }
}

variables {
  name = "example"
  origins = {
    site = { s3 = { arn = "arn:aws:s3:::example-site", bucket_regional_domain_name = "example-site.s3.ca-central-1.amazonaws.com" } }
  }
  default_behavior = { origin = "site" }
  access_logs      = { enabled = false }
}

run "asks_for_no_metric_that_costs_apart_by_default" {
  command = plan

  assert {
    condition     = length(aws_cloudfront_monitoring_subscription.this) == 0
    error_message = "The metrics that cost apart must be off by default."
  }
}

# Out of the real apply for being a security boundary: the test role turns on no metric.
run "turns_the_additional_metrics_on" {
  command = plan

  variables {
    detailed_metrics = true
  }

  assert {
    condition = (
      aws_cloudfront_monitoring_subscription.this[0].distribution_id == "E2EXAMPLE" &&
      aws_cloudfront_monitoring_subscription.this[0].monitoring_subscription[0].realtime_metrics_subscription_config[0].realtime_metrics_subscription_status == "Enabled"
    )
    error_message = "detailed_metrics must turn on the additional metrics of the distribution."
  }
}
