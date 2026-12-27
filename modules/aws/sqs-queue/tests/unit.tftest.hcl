mock_provider "aws" {}

variables {
  name = "orders"
}

run "creates_only_an_encrypted_standard_queue_by_default" {
  command = plan

  assert {
    condition     = aws_sqs_queue.this.name == "orders" && !aws_sqs_queue.this.fifo_queue
    error_message = "The default must be a standard queue with the given name."
  }

  assert {
    condition     = aws_sqs_queue.this.sqs_managed_sse_enabled && aws_sqs_queue.this.kms_master_key_id == null
    error_message = "The default must be encryption with the key managed by SQS."
  }

  assert {
    condition     = length(aws_sqs_queue_policy.this) == 0
    error_message = "No access policy is expected by default."
  }

  assert {
    condition = (
      length(aws_sqs_queue.dead_letter) == 0 &&
      length(aws_sqs_queue_redrive_policy.this) == 0 &&
      length(aws_sqs_queue_redrive_allow_policy.dead_letter) == 0 &&
      output.dead_letter_queue_arn == null
    )
    error_message = "No dead-letter queue is expected by default."
  }
}

run "accepts_a_name_of_80_characters_when_no_suffix_is_added" {
  command = plan

  variables {
    name = join("", [for _ in range(80) : "x"])
  }

  assert {
    condition     = length(aws_sqs_queue.this.name) == 80
    error_message = "The suffixes must only count towards the limit when they are added."
  }
}

run "applies_the_message_settings" {
  command = plan

  variables {
    visibility_timeout_seconds = 43200
    message_retention_seconds  = 1209600
    delay_seconds              = 900
    max_message_size           = 1048576
    receive_wait_time_seconds  = 20
  }

  assert {
    condition = (
      aws_sqs_queue.this.visibility_timeout_seconds == 43200 &&
      aws_sqs_queue.this.message_retention_seconds == 1209600 &&
      aws_sqs_queue.this.delay_seconds == 900 &&
      aws_sqs_queue.this.max_message_size == 1048576 &&
      aws_sqs_queue.this.receive_wait_time_seconds == 20
    )
    error_message = "The queue must accept the highest value SQS allows in each setting."
  }
}

run "creates_a_fifo_queue" {
  command = plan

  variables {
    fifo = { content_based_deduplication = true, deduplication_scope = "queue" }
  }

  assert {
    condition     = aws_sqs_queue.this.name == "orders.fifo" && aws_sqs_queue.this.fifo_queue
    error_message = "A FIFO queue must have the .fifo suffix, which SQS requires."
  }

  assert {
    condition = (
      aws_sqs_queue.this.content_based_deduplication &&
      aws_sqs_queue.this.deduplication_scope == "queue" &&
      aws_sqs_queue.this.fifo_throughput_limit == "perQueue"
    )
    error_message = "The queue must have the given FIFO options."
  }
}

run "encrypts_with_a_kms_key" {
  command = plan

  variables {
    encryption = { kms_key_id = "alias/aws/sqs", kms_data_key_reuse_period_seconds = 3600 }
  }

  assert {
    condition = (
      aws_sqs_queue.this.kms_master_key_id == "alias/aws/sqs" &&
      aws_sqs_queue.this.kms_data_key_reuse_period_seconds == 3600
    )
    error_message = "The queue must use the given KMS key and data key reuse period."
  }
}

run "turns_encryption_off_only_on_request" {
  command = plan

  variables {
    encryption = { enabled = false }
  }

  assert {
    condition     = !aws_sqs_queue.this.sqs_managed_sse_enabled && aws_sqs_queue.this.kms_master_key_id == null
    error_message = "The queue must not be encrypted when encryption.enabled is false."
  }
}

run "takes_the_access_policy_as_content" {
  command = plan

  variables {
    access_policy = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }

  assert {
    condition     = jsondecode(aws_sqs_queue_policy.this[0].policy) == { Version = "2012-10-17", Statement = [] }
    error_message = "The queue must have the given access policy."
  }
}

run "takes_the_access_policy_from_a_file" {
  command = plan

  variables {
    access_policy = { file = "tests/access-policy.json" }
  }

  assert {
    condition     = jsondecode(aws_sqs_queue_policy.this[0].policy).Statement[0].Action == "sqs:SendMessage"
    error_message = "The queue must have the access policy written in the file."
  }
}

run "accepts_an_access_policy_that_names_the_queue" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix = "test-"
  }

  assert {
    condition     = output.name == "test-complete.fifo"
    error_message = "A policy with the ARN of the queue it belongs to must not prevent the plan."
  }
}

run "dead_letter_queue_inherits_the_settings_of_the_main_queue" {
  command = plan

  variables {
    visibility_timeout_seconds = 60
    message_retention_seconds  = 86400
    delay_seconds              = 10
    max_message_size           = 2048
    receive_wait_time_seconds  = 5
    encryption                 = { kms_key_id = "alias/aws/sqs", kms_data_key_reuse_period_seconds = 3600 }
    dead_letter_queue          = {}
  }

  assert {
    condition = (
      aws_sqs_queue.dead_letter[0].visibility_timeout_seconds == 60 &&
      aws_sqs_queue.dead_letter[0].message_retention_seconds == 86400 &&
      aws_sqs_queue.dead_letter[0].delay_seconds == 10 &&
      aws_sqs_queue.dead_letter[0].max_message_size == 2048 &&
      aws_sqs_queue.dead_letter[0].receive_wait_time_seconds == 5
    )
    error_message = "Settings left out of dead_letter_queue must come from the main queue."
  }

  assert {
    condition = (
      aws_sqs_queue.dead_letter[0].kms_master_key_id == "alias/aws/sqs" &&
      aws_sqs_queue.dead_letter[0].kms_data_key_reuse_period_seconds == 3600
    )
    error_message = "The dead-letter queue must be encrypted like the main queue."
  }
}

run "dead_letter_queue_settings_override_the_inherited_ones" {
  command = plan

  variables {
    visibility_timeout_seconds = 60
    message_retention_seconds  = 86400
    delay_seconds              = 10
    max_message_size           = 2048
    receive_wait_time_seconds  = 5
    dead_letter_queue = {
      visibility_timeout_seconds = 0
      message_retention_seconds  = 60
      delay_seconds              = 0
      max_message_size           = 1024
      receive_wait_time_seconds  = 0
    }
  }

  assert {
    condition = (
      aws_sqs_queue.dead_letter[0].visibility_timeout_seconds == 0 &&
      aws_sqs_queue.dead_letter[0].message_retention_seconds == 60 &&
      aws_sqs_queue.dead_letter[0].delay_seconds == 0 &&
      aws_sqs_queue.dead_letter[0].max_message_size == 1024 &&
      aws_sqs_queue.dead_letter[0].receive_wait_time_seconds == 0
    )
    error_message = "Settings given in dead_letter_queue must win, down to the lowest value SQS allows."
  }

  assert {
    condition     = aws_sqs_queue.dead_letter[0].sqs_managed_sse_enabled
    error_message = "The dead-letter queue must be encrypted by default."
  }
}

run "dead_letter_queue_of_a_fifo_queue_is_fifo" {
  command = plan

  variables {
    fifo              = { content_based_deduplication = true, throughput_limit = "perMessageGroupId" }
    dead_letter_queue = {}
  }

  assert {
    condition     = aws_sqs_queue.dead_letter[0].name == "orders-dlq.fifo" && aws_sqs_queue.dead_letter[0].fifo_queue
    error_message = "SQS only accepts a FIFO queue as the dead-letter queue of a FIFO queue."
  }

  assert {
    condition = (
      aws_sqs_queue.dead_letter[0].content_based_deduplication &&
      aws_sqs_queue.dead_letter[0].deduplication_scope == "messageGroup" &&
      aws_sqs_queue.dead_letter[0].fifo_throughput_limit == "perMessageGroupId"
    )
    error_message = "FIFO options left out of dead_letter_queue must come from the main queue."
  }
}

run "dead_letter_queue_accepts_its_own_fifo_options" {
  command = plan

  variables {
    fifo              = { content_based_deduplication = true, throughput_limit = "perMessageGroupId" }
    dead_letter_queue = { fifo = { deduplication_scope = "queue" } }
  }

  assert {
    condition = (
      !aws_sqs_queue.dead_letter[0].content_based_deduplication &&
      aws_sqs_queue.dead_letter[0].deduplication_scope == "queue" &&
      aws_sqs_queue.dead_letter[0].fifo_throughput_limit == "perQueue"
    )
    error_message = "dead_letter_queue.fifo must replace all the FIFO options of the main queue."
  }
}

run "moves_messages_only_from_the_main_queue_to_the_dead_letter_queue" {
  command = plan

  variables {
    dead_letter_queue = { max_receive_count = 3 }
  }

  override_resource {
    target          = aws_sqs_queue.this
    override_during = plan
    values = {
      arn = "arn:aws:sqs:ca-central-1:123456789012:orders"
      url = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders"
    }
  }

  override_resource {
    target          = aws_sqs_queue.dead_letter[0]
    override_during = plan
    values = {
      arn = "arn:aws:sqs:ca-central-1:123456789012:orders-dlq"
      url = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders-dlq"
    }
  }

  assert {
    condition     = aws_sqs_queue_redrive_policy.this[0].queue_url == output.url
    error_message = "The redrive policy belongs to the main queue."
  }

  assert {
    condition = jsondecode(aws_sqs_queue_redrive_policy.this[0].redrive_policy) == {
      deadLetterTargetArn = "arn:aws:sqs:ca-central-1:123456789012:orders-dlq"
      maxReceiveCount     = 3
    }
    error_message = "The main queue must send its messages to the dead-letter queue after the given number of receives."
  }

  assert {
    condition     = aws_sqs_queue_redrive_allow_policy.dead_letter[0].queue_url == "https://sqs.ca-central-1.amazonaws.com/123456789012/orders-dlq"
    error_message = "The redrive allow policy belongs to the dead-letter queue."
  }

  assert {
    condition = jsondecode(aws_sqs_queue_redrive_allow_policy.dead_letter[0].redrive_allow_policy) == {
      redrivePermission = "byQueue"
      sourceQueueArns   = ["arn:aws:sqs:ca-central-1:123456789012:orders"]
    }
    error_message = "Only the main queue may use the dead-letter queue."
  }

  assert {
    condition = (
      output.name == "orders" &&
      output.arn == "arn:aws:sqs:ca-central-1:123456789012:orders" &&
      output.url == "https://sqs.ca-central-1.amazonaws.com/123456789012/orders" &&
      output.dead_letter_queue_arn == "arn:aws:sqs:ca-central-1:123456789012:orders-dlq"
    )
    error_message = "The outputs must identify both queues."
  }
}

run "tags_both_queues" {
  command = plan

  variables {
    dead_letter_queue = {}
    tags              = { team = "orders" }
  }

  assert {
    condition     = aws_sqs_queue.this.tags == tomap({ team = "orders" })
    error_message = "The main queue must have the given tags."
  }

  assert {
    condition     = aws_sqs_queue.dead_letter[0].tags == tomap({ team = "orders" })
    error_message = "The dead-letter queue must have the given tags."
  }
}

run "rejects_a_name_with_the_fifo_suffix" {
  command = plan

  variables {
    name = "orders.fifo"
  }

  expect_failures = [var.name]
}

run "rejects_a_name_too_long_for_the_suffixes" {
  command = plan

  variables {
    name              = join("", [for _ in range(72) : "x"])
    fifo              = {}
    dead_letter_queue = {}
  }

  expect_failures = [var.name]
}

run "rejects_an_unknown_deduplication_scope" {
  command = plan

  variables {
    fifo = { deduplication_scope = "message" }
  }

  expect_failures = [var.fifo]
}

run "gives_high_throughput_only_to_the_dead_letter_queue" {
  command = plan

  variables {
    fifo              = { deduplication_scope = "queue" }
    dead_letter_queue = { fifo = { deduplication_scope = "messageGroup", throughput_limit = "perMessageGroupId" } }
  }

  assert {
    condition     = aws_sqs_queue.dead_letter[0].fifo_throughput_limit == "perMessageGroupId" && aws_sqs_queue.this.fifo_throughput_limit == "perQueue"
    error_message = "The dead-letter queue must have the throughput that its own fifo asks for."
  }
}

run "rejects_an_unknown_throughput_limit" {
  command = plan

  variables {
    fifo = { throughput_limit = "perGroup" }
  }

  expect_failures = [var.fifo]
}

run "rejects_high_throughput_without_the_message_group_scope" {
  command = plan

  variables {
    fifo = { deduplication_scope = "queue", throughput_limit = "perMessageGroupId" }
  }

  expect_failures = [var.fifo]
}

run "rejects_a_long_visibility_timeout" {
  command = plan

  variables {
    visibility_timeout_seconds = 43201
  }

  expect_failures = [var.visibility_timeout_seconds]
}

run "rejects_a_negative_visibility_timeout" {
  command = plan

  variables {
    visibility_timeout_seconds = -1
  }

  expect_failures = [var.visibility_timeout_seconds]
}

run "rejects_a_short_message_retention" {
  command = plan

  variables {
    message_retention_seconds = 59
  }

  expect_failures = [var.message_retention_seconds]
}

run "rejects_a_long_message_retention" {
  command = plan

  variables {
    message_retention_seconds = 1209601
  }

  expect_failures = [var.message_retention_seconds]
}

run "rejects_a_long_delay" {
  command = plan

  variables {
    delay_seconds = 901
  }

  expect_failures = [var.delay_seconds]
}

run "rejects_a_negative_delay" {
  command = plan

  variables {
    delay_seconds = -1
  }

  expect_failures = [var.delay_seconds]
}

run "rejects_a_max_message_size_above_1_mib" {
  command = plan

  variables {
    max_message_size = 1048577
  }

  expect_failures = [var.max_message_size]
}

run "rejects_a_max_message_size_below_1_kib" {
  command = plan

  variables {
    max_message_size = 1023
  }

  expect_failures = [var.max_message_size]
}

run "rejects_a_long_receive_wait_time" {
  command = plan

  variables {
    receive_wait_time_seconds = 21
  }

  expect_failures = [var.receive_wait_time_seconds]
}

run "rejects_a_negative_receive_wait_time" {
  command = plan

  variables {
    receive_wait_time_seconds = -1
  }

  expect_failures = [var.receive_wait_time_seconds]
}

run "rejects_a_kms_key_with_encryption_off" {
  command = plan

  variables {
    encryption = { enabled = false, kms_key_id = "alias/aws/sqs" }
  }

  expect_failures = [var.encryption]
}

run "rejects_a_short_data_key_reuse_period" {
  command = plan

  variables {
    encryption = { kms_key_id = "alias/aws/sqs", kms_data_key_reuse_period_seconds = 59 }
  }

  expect_failures = [var.encryption]
}

run "rejects_a_long_data_key_reuse_period" {
  command = plan

  variables {
    encryption = { kms_key_id = "alias/aws/sqs", kms_data_key_reuse_period_seconds = 86401 }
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

run "rejects_a_max_receive_count_of_zero" {
  command = plan

  variables {
    dead_letter_queue = { max_receive_count = 0 }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_a_max_receive_count_above_1000" {
  command = plan

  variables {
    dead_letter_queue = { max_receive_count = 1001 }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_a_long_visibility_timeout_in_the_dead_letter_queue" {
  command = plan

  variables {
    dead_letter_queue = { visibility_timeout_seconds = 43201 }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_a_negative_visibility_timeout_in_the_dead_letter_queue" {
  command = plan

  variables {
    dead_letter_queue = { visibility_timeout_seconds = -1 }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_a_short_message_retention_in_the_dead_letter_queue" {
  command = plan

  variables {
    dead_letter_queue = { message_retention_seconds = 59 }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_a_long_message_retention_in_the_dead_letter_queue" {
  command = plan

  variables {
    dead_letter_queue = { message_retention_seconds = 1209601 }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_a_long_delay_in_the_dead_letter_queue" {
  command = plan

  variables {
    dead_letter_queue = { delay_seconds = 901 }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_a_negative_delay_in_the_dead_letter_queue" {
  command = plan

  variables {
    dead_letter_queue = { delay_seconds = -1 }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_a_max_message_size_above_1_mib_in_the_dead_letter_queue" {
  command = plan

  variables {
    dead_letter_queue = { max_message_size = 1048577 }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_a_max_message_size_below_1_kib_in_the_dead_letter_queue" {
  command = plan

  variables {
    dead_letter_queue = { max_message_size = 1023 }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_a_long_receive_wait_time_in_the_dead_letter_queue" {
  command = plan

  variables {
    dead_letter_queue = { receive_wait_time_seconds = 21 }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_a_negative_receive_wait_time_in_the_dead_letter_queue" {
  command = plan

  variables {
    dead_letter_queue = { receive_wait_time_seconds = -1 }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_fifo_options_in_the_dead_letter_queue_of_a_standard_queue" {
  command = plan

  variables {
    dead_letter_queue = { fifo = {} }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_an_unknown_deduplication_scope_in_the_dead_letter_queue" {
  command = plan

  variables {
    fifo              = {}
    dead_letter_queue = { fifo = { deduplication_scope = "message" } }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_an_unknown_throughput_limit_in_the_dead_letter_queue" {
  command = plan

  variables {
    fifo              = {}
    dead_letter_queue = { fifo = { throughput_limit = "perGroup" } }
  }

  expect_failures = [var.dead_letter_queue]
}

run "rejects_high_throughput_without_the_message_group_scope_in_the_dead_letter_queue" {
  command = plan

  variables {
    fifo              = {}
    dead_letter_queue = { fifo = { deduplication_scope = "queue", throughput_limit = "perMessageGroupId" } }
  }

  expect_failures = [var.dead_letter_queue]
}
