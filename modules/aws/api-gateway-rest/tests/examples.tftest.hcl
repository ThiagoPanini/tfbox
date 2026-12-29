mock_provider "aws" {}

# The example takes from other resources the ARN of the functions, of an alias and of a listener, the
# URL of a queue and the network, which a filter of a for_each must not depend on.
run "accepts_what_is_only_known_at_the_apply" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix = "tfbox-test-12345-1-agr-"
  }

  override_data {
    target = data.aws_vpc.default
    values = { id = "vpc-0123456789" }
  }

  override_data {
    target = data.aws_subnets.default
    values = { ids = ["subnet-a", "subnet-b"] }
  }

  override_data {
    target = data.aws_availability_zones.available
    values = { names = ["ca-central-1a", "ca-central-1b"] }
  }

  assert {
    condition     = output.name == "tfbox-test-12345-1-agr-complete" && output.stage_name == "live"
    error_message = "The names of the example must start with the prefix the CI gives."
  }

  assert {
    condition     = length(output.client_key_ids) == 1
    error_message = "The complete example must create a key, which the second API takes."
  }
}
