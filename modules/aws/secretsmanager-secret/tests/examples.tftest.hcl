# Without the ARN of the secret, which a plan does not know yet: what depends on it, or on a value that
# another resource creates, to decide how many resources there are would fail here, as in a real plan.
mock_provider "aws" {}

run "accepts_neighbours_that_do_not_exist_yet" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix = "test-"
  }

  assert {
    condition     = toset(keys(output.version_ids)) == toset(["SESSION_SECRET", "SIGNING_KEY", "WEBHOOK_TOKEN"])
    error_message = "A value that is created in the same apply, and a policy that names the secret, must not prevent the plan."
  }

  assert {
    condition     = toset(keys(output.replica_arns)) == toset(["us-east-2"])
    error_message = "The second secret of the example must have a replica."
  }
}
