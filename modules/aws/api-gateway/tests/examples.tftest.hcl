mock_provider "aws" {}

# The example takes from other resources the ARN of the functions and of an alias, which a filter of
# a for_each must not depend on, and the network of the load balancer.
run "accepts_what_is_only_known_at_the_apply" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix = "tfbox-test-12345-1-ag-"
  }

  override_data {
    target = data.aws_vpc.default
    values = { id = "vpc-0123456789" }
  }

  override_data {
    target = data.aws_subnets.default
    values = { ids = ["subnet-a", "subnet-b"] }
  }

  assert {
    condition     = output.name == "tfbox-test-12345-1-ag-complete" && output.log_group_name == "/aws/apigateway/tfbox-test-12345-1-ag-complete"
    error_message = "The names of the example must start with the prefix the CI gives."
  }
}
