mock_provider "aws" {}

variables {
  name = "photos"
}

run "has_no_accelerated_endpoint_by_default" {
  command = plan

  assert {
    condition     = length(aws_s3_bucket_accelerate_configuration.this) == 0
    error_message = "The accelerated endpoint is charged apart, and must be off by default."
  }
}

run "accelerates_transfers_on_request" {
  command = plan

  variables {
    transfer_acceleration = true
  }

  assert {
    condition     = aws_s3_bucket_accelerate_configuration.this[0].status == "Enabled"
    error_message = "The bucket must have the accelerated endpoint."
  }
}

run "refuses_acceleration_with_a_dot_in_the_name" {
  command = plan

  variables {
    name                  = "photos.example.com"
    transfer_acceleration = true
  }

  expect_failures = [var.transfer_acceleration]
}
