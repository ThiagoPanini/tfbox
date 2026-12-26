mock_provider "aws" {}

variables {
  name          = "orders"
  partition_key = { name = "customer_id" }
}

run "protects_the_table_against_deletion_by_default" {
  command = plan

  assert {
    condition     = aws_dynamodb_table.this.deletion_protection_enabled
    error_message = "The table must be protected against deletion by default."
  }
}

run "gives_up_the_deletion_protection_only_on_request" {
  command = plan

  variables {
    deletion_protection = false
  }

  assert {
    condition     = !aws_dynamodb_table.this.deletion_protection_enabled
    error_message = "The protection must be off when deletion_protection is false."
  }
}

run "backs_up_the_table_continuously_by_default" {
  command = plan

  assert {
    condition = (
      aws_dynamodb_table.this.point_in_time_recovery[0].enabled &&
      aws_dynamodb_table.this.point_in_time_recovery[0].recovery_period_in_days == 35
    )
    error_message = "The table must have continuous backup of the last 35 days by default."
  }
}

run "turns_the_backup_off_explicitly" {
  command = plan

  variables {
    point_in_time_recovery = { enabled = false }
  }

  # Without the block, the provider leaves on a backup that was on.
  assert {
    condition = (
      length(aws_dynamodb_table.this.point_in_time_recovery) == 1 &&
      aws_dynamodb_table.this.point_in_time_recovery[0].enabled == false
    )
    error_message = "The module must send the backup as disabled, and not leave it out."
  }
}

run "backs_up_the_table_for_the_given_period" {
  command = plan

  variables {
    point_in_time_recovery = { recovery_period_in_days = 1 }
  }

  assert {
    condition = (
      aws_dynamodb_table.this.point_in_time_recovery[0].enabled &&
      aws_dynamodb_table.this.point_in_time_recovery[0].recovery_period_in_days == 1
    )
    error_message = "The backup must stay on and cover the given number of days."
  }
}

run "rejects_a_recovery_period_of_0_days" {
  command = plan

  variables {
    point_in_time_recovery = { recovery_period_in_days = 0 }
  }

  expect_failures = [var.point_in_time_recovery]
}

run "rejects_a_recovery_period_of_36_days" {
  command = plan

  variables {
    point_in_time_recovery = { recovery_period_in_days = 36 }
  }

  expect_failures = [var.point_in_time_recovery]
}

run "rejects_a_recovery_period_with_a_fraction_of_a_day" {
  command = plan

  variables {
    point_in_time_recovery = { recovery_period_in_days = 7.5 }
  }

  expect_failures = [var.point_in_time_recovery]
}
