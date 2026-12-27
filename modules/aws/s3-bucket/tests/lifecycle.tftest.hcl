mock_provider "aws" {}

variables {
  name = "photos"
}

run "deletes_old_versions_and_incomplete_uploads_by_default" {
  command = plan

  assert {
    condition = (
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule) == 1 &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[0].id == "defaults" &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[0].status == "Enabled" &&
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[0].filter) == 1
    )
    error_message = "The module must have one rule of its own, for the whole bucket."
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this[0].rule[0].noncurrent_version_expiration[0].noncurrent_days == 35
    error_message = "An old version must be kept for 35 days."
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this[0].rule[0].expiration[0].expired_object_delete_marker
    error_message = "A delete marker must leave with the last version behind it."
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this[0].rule[0].abort_incomplete_multipart_upload[0].days_after_initiation == 7
    error_message = "The parts of an upload that did not finish must be deleted after 7 days."
  }
}

run "applies_the_given_periods" {
  command = plan

  variables {
    versioning                       = { noncurrent_retention_days = 90 }
    incomplete_upload_retention_days = 1
  }

  assert {
    condition = (
      aws_s3_bucket_lifecycle_configuration.this[0].rule[0].noncurrent_version_expiration[0].noncurrent_days == 90 &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[0].abort_incomplete_multipart_upload[0].days_after_initiation == 1
    )
    error_message = "The rule of the module must have the given periods."
  }
}

run "takes_a_null_period_as_the_default" {
  command = plan

  variables {
    versioning                       = { noncurrent_retention_days = null }
    incomplete_upload_retention_days = null
  }

  assert {
    condition = (
      aws_s3_bucket_lifecycle_configuration.this[0].rule[0].noncurrent_version_expiration[0].noncurrent_days == 35 &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[0].abort_incomplete_multipart_upload[0].days_after_initiation == 7
    )
    error_message = "A null period must mean the default of the module, and not forever."
  }
}

# Turning versioning off deletes no version, and without the rule they would be paid for forever.
run "still_deletes_the_old_versions_of_a_bucket_without_versioning" {
  command = plan

  variables {
    versioning = { enabled = false }
  }

  assert {
    condition = (
      length(aws_s3_bucket_versioning.this) == 0 &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[0].noncurrent_version_expiration[0].noncurrent_days == 35
    )
    error_message = "The old versions must leave with versioning off too."
  }
}

run "keeps_the_old_versions_forever_on_request" {
  command = plan

  variables {
    versioning = { noncurrent_retention_days = 0 }
  }

  assert {
    condition = (
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[0].noncurrent_version_expiration) == 0 &&
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[0].expiration) == 0 &&
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[0].abort_incomplete_multipart_upload) == 1
    )
    error_message = "With 0, the rule must leave the old versions and the delete markers alone, and still delete the incomplete uploads."
  }
}

run "keeps_the_incomplete_uploads_forever_on_request" {
  command = plan

  variables {
    incomplete_upload_retention_days = 0
  }

  assert {
    condition = (
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[0].abort_incomplete_multipart_upload) == 0 &&
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[0].noncurrent_version_expiration) == 1
    )
    error_message = "With 0, the rule must leave the incomplete uploads alone, and still delete the old versions."
  }
}

run "has_no_rule_of_its_own_with_both_periods_at_zero" {
  command = plan

  variables {
    versioning                       = { noncurrent_retention_days = 0 }
    incomplete_upload_retention_days = 0
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this) == 0
    error_message = "AWS refuses a rule that does nothing, and a configuration without rules."
  }
}

run "refuses_a_fraction_of_a_day_for_the_old_versions" {
  command = plan

  variables {
    versioning = { noncurrent_retention_days = 1.5 }
  }

  expect_failures = [var.versioning]
}

run "refuses_a_negative_period_for_the_incomplete_uploads" {
  command = plan

  variables {
    incomplete_upload_retention_days = -1
  }

  expect_failures = [var.incomplete_upload_retention_days]
}
