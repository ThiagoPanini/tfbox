mock_provider "aws" {}

variables {
  name = "orders"
}

run "creates_only_the_queue_by_default" {
  command = plan

  assert {
    condition     = aws_sqs_queue.this.name == "orders"
    error_message = "The queue must keep the given name."
  }

  assert {
    condition     = length(aws_sqs_queue.dead_letter) == 0
    error_message = "No dead-letter queue is expected by default."
  }
}

run "derived_names_start_with_the_queue_name" {
  command = plan

  variables {
    dead_letter_queue = {}
  }

  assert {
    condition     = startswith(aws_sqs_queue.dead_letter[0].name, "orders")
    error_message = "The dead-letter queue name must start with the queue name."
  }
}

# A unit test sets the region of the module: only a provider may not.
run "takes_another_region" {
  command = plan

  variables {
    region = "us-east-1"
  }

  assert {
    condition     = aws_sqs_queue.this.region == "us-east-1"
    error_message = "The queue must be in the region asked for."
  }
}

run "rejects_a_long_name" {
  command = plan

  variables {
    name = join("", [for _ in range(77) : "x"])
  }

  expect_failures = [var.name]
}

run "rejects_a_short_retention" {
  command = plan

  variables {
    dead_letter_queue = { message_retention_seconds = 59 }
  }

  expect_failures = [var.dead_letter_queue]
}
