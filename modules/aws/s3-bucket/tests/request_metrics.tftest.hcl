mock_provider "aws" {}

variables {
  name = "photos"
}

run "has_no_request_metrics_by_default" {
  command = plan

  assert {
    condition     = length(aws_s3_bucket_metric.this) == 0
    error_message = "Request metrics are charged apart, and must be off by default."
  }
}

run "measures_the_requests_of_each_filter" {
  command = plan

  variables {
    request_metrics = {
      EntireBucket = {}
      uploads      = { prefix = "uploads/" }
      reports      = { prefix = "reports/", tags = { team = "sales" } }
    }
  }

  assert {
    condition     = aws_s3_bucket_metric.this["EntireBucket"].name == "EntireBucket" && length(aws_s3_bucket_metric.this["EntireBucket"].filter) == 0
    error_message = "An entry with nothing in it must measure the whole bucket."
  }

  assert {
    condition     = aws_s3_bucket_metric.this["uploads"].filter[0].prefix == "uploads/" && aws_s3_bucket_metric.this["uploads"].filter[0].tags == null
    error_message = "A prefix alone must be the whole filter."
  }

  assert {
    condition     = aws_s3_bucket_metric.this["reports"].filter[0].prefix == "reports/" && aws_s3_bucket_metric.this["reports"].filter[0].tags == tomap({ team = "sales" })
    error_message = "The filter must have the given prefix and tags."
  }
}

run "refuses_a_metric_name_that_cloudwatch_does_not_take" {
  command = plan

  variables {
    request_metrics = { "uploads/images" = { prefix = "uploads/images/" } }
  }

  expect_failures = [var.request_metrics]
}
