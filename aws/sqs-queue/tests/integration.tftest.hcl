# Each run applies its own resources, and SQS makes the provider wait for minutes.
test {
  parallel = true
}

variable "name_prefix" {
  type = string
}

run "basic" {
  command = apply

  module {
    source = "./examples/basic"
  }

  assert {
    condition     = output.name == "${var.name_prefix}basic"
    error_message = "The queue must be created with the given name."
  }

  assert {
    condition     = endswith(output.arn, ":${output.name}") && endswith(output.url, "/${output.name}")
    error_message = "The ARN and the URL must be those of the queue."
  }
}

run "complete" {
  command = apply

  module {
    source = "./examples/complete"
  }

  assert {
    condition     = output.name == "${var.name_prefix}complete.fifo"
    error_message = "The FIFO queue must be created with the given name and the .fifo suffix."
  }

  assert {
    condition     = endswith(output.arn, ":${output.name}") && endswith(output.url, "/${output.name}")
    error_message = "The ARN and the URL must be those of the queue."
  }

  assert {
    condition     = endswith(output.dead_letter_queue_arn, ":${var.name_prefix}complete-dlq.fifo")
    error_message = "The FIFO queue must have a FIFO dead-letter queue."
  }
}

run "stored_attributes" {
  command = apply

  variables {
    name                       = "${var.name_prefix}attributes"
    visibility_timeout_seconds = 60
    dead_letter_queue          = { message_retention_seconds = 1209600 }
  }

  assert {
    condition = (
      aws_sqs_queue.this.visibility_timeout_seconds == 60 &&
      aws_sqs_queue.this.message_retention_seconds == 345600 &&
      aws_sqs_queue.this.sqs_managed_sse_enabled
    )
    error_message = "The main queue must have the given settings and be encrypted."
  }

  assert {
    condition = (
      aws_sqs_queue.dead_letter[0].visibility_timeout_seconds == 60 &&
      aws_sqs_queue.dead_letter[0].message_retention_seconds == 1209600 &&
      aws_sqs_queue.dead_letter[0].sqs_managed_sse_enabled
    )
    error_message = "The dead-letter queue must mix its own settings with the inherited ones and be encrypted."
  }

  assert {
    condition = jsondecode(aws_sqs_queue_redrive_policy.this[0].redrive_policy) == {
      deadLetterTargetArn = output.dead_letter_queue_arn
      maxReceiveCount     = 5
    }
    error_message = "The main queue must send its messages to the dead-letter queue."
  }

  assert {
    condition = jsondecode(aws_sqs_queue_redrive_allow_policy.dead_letter[0].redrive_allow_policy) == {
      redrivePermission = "byQueue"
      sourceQueueArns   = [output.arn]
    }
    error_message = "Only the main queue may use the dead-letter queue."
  }
}
