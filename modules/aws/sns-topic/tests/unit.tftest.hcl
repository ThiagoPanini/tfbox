mock_provider "aws" {}

variables {
  name = "orders"
}

run "creates_only_an_encrypted_standard_topic_by_default" {
  command = plan

  assert {
    condition     = aws_sns_topic.this.name == "orders" && !aws_sns_topic.this.fifo_topic
    error_message = "The default must be a standard topic with the given name."
  }

  assert {
    condition     = aws_sns_topic.this.kms_master_key_id == "alias/aws/sns"
    error_message = "The default must be encryption with the AWS managed key of SNS."
  }

  assert {
    condition     = length(aws_sns_topic_policy.this) == 0
    error_message = "No access policy is expected by default."
  }

  assert {
    condition     = length(aws_sns_topic_subscription.this) == 0
    error_message = "No subscription is expected by default."
  }

  assert {
    condition     = length(aws_sns_topic_data_protection_policy.this) == 0
    error_message = "No data protection policy is expected by default."
  }
}

run "applies_the_display_name_and_the_tags" {
  command = plan

  variables {
    display_name = join("", [for _ in range(100) : "x"])
    tags         = { team = "orders" }
  }

  assert {
    condition     = length(aws_sns_topic.this.display_name) == 100
    error_message = "The topic must accept the longest display name SNS allows."
  }

  assert {
    condition     = aws_sns_topic.this.tags == tomap({ team = "orders" })
    error_message = "The topic must have the given tags."
  }
}

run "creates_a_fifo_topic" {
  command = plan

  variables {
    fifo = { content_based_deduplication = true }
  }

  assert {
    condition     = aws_sns_topic.this.name == "orders.fifo" && aws_sns_topic.this.fifo_topic
    error_message = "A FIFO topic must have the .fifo suffix, which SNS requires."
  }

  assert {
    condition     = aws_sns_topic.this.content_based_deduplication
    error_message = "The topic must have the given FIFO options."
  }
}

run "accepts_a_name_of_256_characters_when_no_suffix_is_added" {
  command = plan

  variables {
    name = join("", [for _ in range(256) : "x"])
  }

  assert {
    condition     = length(aws_sns_topic.this.name) == 256
    error_message = "The .fifo suffix must only count towards the limit when it is added."
  }
}

run "encrypts_with_a_given_kms_key" {
  command = plan

  variables {
    encryption = { kms_key_id = "alias/orders" }
  }

  assert {
    condition     = aws_sns_topic.this.kms_master_key_id == "alias/orders"
    error_message = "The topic must use the given KMS key."
  }
}

run "turns_encryption_off_only_on_request" {
  command = plan

  variables {
    encryption = { enabled = false }
  }

  assert {
    condition     = aws_sns_topic.this.kms_master_key_id == null
    error_message = "The topic must not be encrypted when encryption.enabled is false."
  }
}

run "takes_the_access_policy_as_content" {
  command = plan

  variables {
    access_policy = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }

  assert {
    condition     = jsondecode(aws_sns_topic_policy.this[0].policy) == { Version = "2012-10-17", Statement = [] }
    error_message = "The topic must have the given access policy."
  }
}

run "takes_the_access_policy_from_a_file" {
  command = plan

  variables {
    access_policy = { file = "tests/access-policy.json" }
  }

  assert {
    condition     = jsondecode(aws_sns_topic_policy.this[0].policy).Statement[0].Action == "sns:Publish"
    error_message = "The topic must have the access policy written in the file."
  }
}

run "accepts_an_access_policy_that_names_the_topic" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix = "test-"
  }

  assert {
    condition     = output.name == "test-complete.fifo"
    error_message = "A policy with the ARN of the topic it belongs to must not prevent the plan."
  }
}

run "creates_the_subscriptions" {
  command = plan

  variables {
    subscriptions = {
      billing = {
        protocol             = "sqs"
        endpoint             = "arn:aws:sqs:ca-central-1:123456789012:billing"
        raw_message_delivery = true
      }
      partner = {
        protocol               = "https"
        endpoint               = "https://example.com/orders"
        endpoint_auto_confirms = true
      }
    }
  }

  override_resource {
    target          = aws_sns_topic.this
    override_during = plan
    values = {
      arn = "arn:aws:sns:ca-central-1:123456789012:orders"
      id  = "arn:aws:sns:ca-central-1:123456789012:orders"
    }
  }

  assert {
    condition     = keys(aws_sns_topic_subscription.this) == ["billing", "partner"]
    error_message = "Each subscription must be identified by its key."
  }

  assert {
    condition = (
      aws_sns_topic_subscription.this["billing"].topic_arn == "arn:aws:sns:ca-central-1:123456789012:orders" &&
      aws_sns_topic_subscription.this["billing"].protocol == "sqs" &&
      aws_sns_topic_subscription.this["billing"].endpoint == "arn:aws:sqs:ca-central-1:123456789012:billing" &&
      aws_sns_topic_subscription.this["billing"].raw_message_delivery &&
      !aws_sns_topic_subscription.this["billing"].endpoint_auto_confirms
    )
    error_message = "The queue must receive the raw messages of the topic."
  }

  assert {
    condition = (
      aws_sns_topic_subscription.this["partner"].endpoint_auto_confirms &&
      !aws_sns_topic_subscription.this["partner"].raw_message_delivery
    )
    error_message = "The endpoint must confirm the subscription by itself and receive messages in the SNS format."
  }

  assert {
    condition = (
      output.name == "orders" &&
      output.arn == "arn:aws:sns:ca-central-1:123456789012:orders" &&
      output.id == "arn:aws:sns:ca-central-1:123456789012:orders"
    )
    error_message = "The outputs must identify the topic."
  }
}

run "takes_the_data_protection_policy_as_content" {
  command = plan

  variables {
    data_protection_policy = { json = "{\"Name\":\"orders\",\"Version\":\"2021-06-01\",\"Statement\":[]}" }
  }

  assert {
    condition = jsondecode(aws_sns_topic_data_protection_policy.this[0].policy) == {
      Name      = "orders"
      Version   = "2021-06-01"
      Statement = []
    }
    error_message = "The topic must have the given data protection policy."
  }
}

run "takes_the_data_protection_policy_from_a_file" {
  command = plan

  variables {
    data_protection_policy = { file = "tests/data-protection-policy.json" }
  }

  assert {
    condition     = jsondecode(aws_sns_topic_data_protection_policy.this[0].policy).Statement[0].DataDirection == "Inbound"
    error_message = "The topic must have the data protection policy written in the file."
  }
}

run "rejects_a_kms_key_with_encryption_off" {
  command = plan

  variables {
    encryption = { enabled = false, kms_key_id = "alias/orders" }
  }

  expect_failures = [var.encryption]
}

run "rejects_a_name_with_the_fifo_suffix" {
  command = plan

  variables {
    name = "orders.fifo"
  }

  expect_failures = [var.name]
}

run "rejects_a_name_too_long_for_the_fifo_suffix" {
  command = plan

  variables {
    name = join("", [for _ in range(252) : "x"])
    fifo = {}
  }

  expect_failures = [var.name]
}

run "rejects_a_long_display_name" {
  command = plan

  variables {
    display_name = join("", [for _ in range(101) : "x"])
  }

  expect_failures = [var.display_name]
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

run "rejects_an_unknown_subscription_protocol" {
  command = plan

  variables {
    subscriptions = {
      billing = { protocol = "queue", endpoint = "arn:aws:sqs:ca-central-1:123456789012:billing" }
    }
  }

  expect_failures = [var.subscriptions]
}

run "rejects_raw_message_delivery_to_a_function" {
  command = plan

  variables {
    subscriptions = {
      billing = {
        protocol             = "lambda"
        endpoint             = "arn:aws:lambda:ca-central-1:123456789012:function:billing"
        raw_message_delivery = true
      }
    }
  }

  expect_failures = [var.subscriptions]
}

run "rejects_a_subscription_of_a_function_to_a_fifo_topic" {
  command = plan

  variables {
    fifo = {}
    subscriptions = {
      billing = { protocol = "lambda", endpoint = "arn:aws:lambda:ca-central-1:123456789012:function:billing" }
    }
  }

  expect_failures = [var.subscriptions]
}

run "rejects_a_data_protection_policy_given_twice" {
  command = plan

  variables {
    data_protection_policy = { json = "{}", file = "tests/data-protection-policy.json" }
  }

  expect_failures = [var.data_protection_policy]
}

run "rejects_an_empty_data_protection_policy" {
  command = plan

  variables {
    data_protection_policy = {}
  }

  expect_failures = [var.data_protection_policy]
}

run "rejects_a_data_protection_policy_on_a_fifo_topic" {
  command = plan

  variables {
    fifo                   = {}
    data_protection_policy = { file = "tests/data-protection-policy.json" }
  }

  expect_failures = [var.data_protection_policy]
}
