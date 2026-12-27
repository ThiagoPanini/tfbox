# Without the ARN of the bucket, which a plan does not know yet: what depends on it to decide how many
# resources there are would fail here, as it would in a real plan.
mock_provider "aws" {
  # What the examples put in the names.
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }

  mock_data "aws_region" {
    defaults = { region = "ca-central-1" }
  }
}

run "accepts_neighbours_that_name_the_bucket" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix = "test-"
  }

  assert {
    condition     = output.name == "test-complete-123456789012-ca-central-1-an"
    error_message = "Policies and roles with the ARN of a bucket that does not exist yet must not prevent the plan."
  }
}
