mock_provider "aws" {}

variables {
  name = "photos"
}

run "has_no_access_log_by_default" {
  command = plan

  assert {
    condition     = length(aws_s3_bucket_logging.this) == 0
    error_message = "The access log must be off by default."
  }
}

run "writes_the_access_log_under_the_name_of_the_bucket" {
  command = plan

  variables {
    logs = { bucket = "logs" }
  }

  assert {
    condition     = aws_s3_bucket_logging.this[0].target_bucket == "logs" && aws_s3_bucket_logging.this[0].target_prefix == "photos/"
    error_message = "The log must go to the given bucket, apart from the ones of other buckets."
  }
}

run "writes_the_access_log_with_the_given_prefix" {
  command = plan

  variables {
    logs = { bucket = "logs", prefix = "access/photos/" }
  }

  assert {
    condition     = aws_s3_bucket_logging.this[0].target_prefix == "access/photos/"
    error_message = "The given prefix must replace the name of the bucket."
  }
}

run "writes_the_access_log_with_no_prefix" {
  command = plan

  variables {
    logs = { bucket = "logs", prefix = "" }
  }

  assert {
    condition     = aws_s3_bucket_logging.this[0].target_prefix == ""
    error_message = "An empty prefix must write the log at the root of the other bucket."
  }
}

run "refuses_the_bucket_as_the_destination_of_its_own_log" {
  command = plan

  variables {
    logs = { bucket = "photos" }
  }

  expect_failures = [var.logs]
}
