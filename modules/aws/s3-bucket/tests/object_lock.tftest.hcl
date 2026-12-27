mock_provider "aws" {}

variables {
  name = "contracts"
}

run "locks_no_object_by_default" {
  command = plan

  assert {
    condition     = length(aws_s3_bucket_object_lock_configuration.this) == 0
    error_message = "A lock cannot be turned off, so it must only come on request."
  }
}

run "locks_the_objects_for_the_given_days" {
  command = plan

  variables {
    object_lock = { days = 30 }
  }

  assert {
    condition = (
      aws_s3_bucket_object_lock_configuration.this[0].rule[0].default_retention[0].mode == "GOVERNANCE" &&
      aws_s3_bucket_object_lock_configuration.this[0].rule[0].default_retention[0].days == 30 &&
      aws_s3_bucket_object_lock_configuration.this[0].rule[0].default_retention[0].years == null
    )
    error_message = "The lock must have the given days, in the mode that an administrator can undo."
  }
}

# Out of the real apply: the test role is kept from what holds a bucket in the account, and nobody
# undoes this mode (security boundary). Nor is a period in years there, for the same reason: the tests
# lock for one day.
run "locks_the_objects_in_compliance_mode" {
  command = plan

  variables {
    object_lock = { mode = "COMPLIANCE", years = 7 }
  }

  assert {
    condition = (
      aws_s3_bucket_object_lock_configuration.this[0].rule[0].default_retention[0].mode == "COMPLIANCE" &&
      aws_s3_bucket_object_lock_configuration.this[0].rule[0].default_retention[0].days == null &&
      aws_s3_bucket_object_lock_configuration.this[0].rule[0].default_retention[0].years == 7
    )
    error_message = "The lock must have the given mode and years."
  }
}

run "locks_the_objects_in_compliance_mode_for_days" {
  command = plan

  variables {
    object_lock = { mode = "COMPLIANCE", days = 30 }
  }

  assert {
    condition     = aws_s3_bucket_object_lock_configuration.this[0].rule[0].default_retention[0].mode == "COMPLIANCE" && aws_s3_bucket_object_lock_configuration.this[0].rule[0].default_retention[0].days == 30
    error_message = "The mode must take a period in days too."
  }
}

run "turns_the_lock_on_with_no_period" {
  command = plan

  variables {
    object_lock = {}
  }

  assert {
    condition     = length(aws_s3_bucket_object_lock_configuration.this) == 1 && length(aws_s3_bucket_object_lock_configuration.this[0].rule) == 0
    error_message = "An empty object must turn the lock on and leave the period to who writes each object."
  }
}

run "takes_a_null_mode_as_the_default" {
  command = plan

  variables {
    object_lock = { mode = null, days = 1 }
  }

  assert {
    condition     = aws_s3_bucket_object_lock_configuration.this[0].rule[0].default_retention[0].mode == "GOVERNANCE"
    error_message = "A null from who passes variables on must mean the mode that can be undone."
  }
}

run "accepts_the_longest_lock" {
  command = plan

  variables {
    object_lock = { years = 100 }
  }

  assert {
    condition     = aws_s3_bucket_object_lock_configuration.this[0].rule[0].default_retention[0].years == 100
    error_message = "The longest period that S3 takes must be accepted."
  }
}

run "refuses_a_lock_without_versioning" {
  command = plan

  variables {
    versioning  = { enabled = false }
    object_lock = {}
  }

  expect_failures = [var.object_lock]
}

run "refuses_a_lock_mode_that_does_not_exist" {
  command = plan

  variables {
    object_lock = { mode = "governance", days = 1 }
  }

  expect_failures = [var.object_lock]
}

run "refuses_a_lock_in_days_and_years" {
  command = plan

  variables {
    object_lock = { days = 1, years = 1 }
  }

  expect_failures = [var.object_lock]
}

run "refuses_a_lock_longer_than_s3_takes" {
  command = plan

  variables {
    object_lock = { days = 36501 }
  }

  expect_failures = [var.object_lock]
}

run "refuses_a_lock_of_no_days" {
  command = plan

  variables {
    object_lock = { days = 0 }
  }

  expect_failures = [var.object_lock]
}

run "refuses_a_lock_of_a_fraction_of_a_day" {
  command = plan

  variables {
    object_lock = { days = 1.5 }
  }

  expect_failures = [var.object_lock]
}

run "refuses_a_lock_of_no_years" {
  command = plan

  variables {
    object_lock = { years = 0 }
  }

  expect_failures = [var.object_lock]
}

run "refuses_a_lock_of_a_fraction_of_a_year" {
  command = plan

  variables {
    object_lock = { years = 1.5 }
  }

  expect_failures = [var.object_lock]
}

run "refuses_a_lock_of_more_than_100_years" {
  command = plan

  variables {
    object_lock = { years = 101 }
  }

  expect_failures = [var.object_lock]
}

run "refuses_compliance_mode_without_a_period" {
  command = plan

  variables {
    object_lock = { mode = "COMPLIANCE" }
  }

  expect_failures = [var.object_lock]
}
