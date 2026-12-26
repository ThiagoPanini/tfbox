mock_provider "aws" {}

variables {
  name          = "orders"
  partition_key = { name = "customer_id" }
}

run "encrypts_with_the_key_of_dynamodb_by_default" {
  command = plan

  # Without the block, the provider leaves the table on the KMS key that it had.
  assert {
    condition = (
      length(aws_dynamodb_table.this.server_side_encryption) == 1 &&
      aws_dynamodb_table.this.server_side_encryption[0].enabled == false
    )
    error_message = "The module must send the encryption with KMS as disabled, and not leave it out."
  }
}

run "encrypts_with_the_key_managed_by_aws" {
  command = plan

  variables {
    encryption = {}
  }

  # How the provider writes the key managed by AWS. The refusal below must not reach it.
  override_resource {
    target          = aws_dynamodb_table.this
    override_during = plan
    values          = { server_side_encryption = { kms_key_arn = "" } }
  }

  assert {
    condition     = aws_dynamodb_table.this.server_side_encryption[0].enabled
    error_message = "The table must be encrypted with KMS."
  }
}

run "refuses_to_leave_the_table_on_the_former_key" {
  command = plan

  variables {
    encryption = {}
  }

  # What the provider plans for a table on a key of the caller: the key stays.
  override_resource {
    target          = aws_dynamodb_table.this
    override_during = plan
    values          = { server_side_encryption = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" } }
  }

  expect_failures = [aws_dynamodb_table.this]
}

# Left out of the real apply because of the security boundary: the test role never creates a key.
run "encrypts_with_the_given_key" {
  command = plan

  variables {
    encryption = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" }
  }

  assert {
    condition = (
      aws_dynamodb_table.this.server_side_encryption[0].enabled &&
      aws_dynamodb_table.this.server_side_encryption[0].kms_key_arn == "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555"
    )
    error_message = "The table must be encrypted with the given KMS key."
  }
}

run "takes_the_access_policy_as_content" {
  command = plan

  variables {
    access_policy = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }

  override_resource {
    target          = aws_dynamodb_table.this
    override_during = plan
    values          = { arn = "arn:aws:dynamodb:ca-central-1:123456789012:table/orders" }
  }

  assert {
    condition = (
      aws_dynamodb_resource_policy.this[0].resource_arn == "arn:aws:dynamodb:ca-central-1:123456789012:table/orders" &&
      jsondecode(aws_dynamodb_resource_policy.this[0].policy) == { Version = "2012-10-17", Statement = [] }
    )
    error_message = "The table must have the given access policy."
  }
}

run "takes_the_access_policy_from_a_file" {
  command = plan

  variables {
    access_policy = { file = "tests/access-policy.json" }
  }

  assert {
    condition     = jsondecode(aws_dynamodb_resource_policy.this[0].policy).Statement[0].Action == "dynamodb:GetItem"
    error_message = "The table must have the access policy written in the file."
  }
}

run "accepts_an_access_policy_that_names_the_table" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix = "test-"
  }

  assert {
    condition     = output.name == "test-complete"
    error_message = "A policy with the ARN of the table it belongs to must not prevent the plan."
  }
}

run "rejects_a_kms_alias" {
  command = plan

  variables {
    encryption = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:alias/orders" }
  }

  expect_failures = [var.encryption]
}

run "rejects_an_access_policy_given_twice" {
  command = plan

  variables {
    access_policy = { json = "{}", file = "tests/access-policy.json" }
  }

  expect_failures = [var.access_policy]
}

run "rejects_an_empty_access_policy" {
  command = plan

  variables {
    access_policy = {}
  }

  expect_failures = [var.access_policy]
}
