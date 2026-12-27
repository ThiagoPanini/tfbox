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

run "deletes_the_markers_that_the_rules_of_the_caller_leave_behind" {
  command = plan

  variables {
    versioning                       = { noncurrent_retention_days = 0 }
    incomplete_upload_retention_days = 0
    lifecycle_rules                  = { db = { prefix = "db/", noncurrent_versions = { expire_after_days = 90 } } }
  }

  assert {
    condition = (
      aws_s3_bucket_lifecycle_configuration.this[0].rule[*].id == tolist(["defaults", "db"]) &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[0].expiration[0].expired_object_delete_marker &&
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[0].noncurrent_version_expiration) == 0
    )
    error_message = "No attribute of a rule deletes the delete markers, so the module must, and still leave the old versions to the rule."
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

run "writes_each_form_of_the_filter" {
  command = plan

  variables {
    lifecycle_rules = {
      all     = { all_objects = true, expire_after_days = 365 }
      larger  = { larger_than_bytes = 1048576, expire_after_days = 30 }
      mixed   = { prefix = "videos/", tags = { team = "photos" }, larger_than_bytes = 10, smaller_than_bytes = 100, expire_after_days = 30 }
      prefix  = { prefix = "tmp/", expire_after_days = 1 }
      sizes   = { larger_than_bytes = 10, smaller_than_bytes = 100, expire_after_days = 30 }
      smaller = { smaller_than_bytes = 1024, expire_after_days = 30 }
      tag     = { tags = { keep = "week" }, expire_after_days = 7 }
      tags    = { tags = { keep = "week", team = "photos" }, expire_after_days = 7 }
    }
  }

  assert {
    condition     = join(" ", aws_s3_bucket_lifecycle_configuration.this[0].rule[*].id) == "defaults all larger mixed prefix sizes smaller tag tags"
    error_message = "Each rule must have the name of its entry as ID, next to the rule of the module."
  }

  # AWS takes one condition alone, and two or more only inside "and".
  assert {
    condition     = join(" ", [for rule in aws_s3_bucket_lifecycle_configuration.this[0].rule : rule.id if length(rule.filter[0].and) > 0]) == "mixed sizes tags"
    error_message = "Only the rules with two conditions or more must have them inside and, where each tag is a condition."
  }

  assert {
    condition = (
      aws_s3_bucket_lifecycle_configuration.this[0].rule[2].filter[0].object_size_greater_than == 1048576 &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[4].filter[0].prefix == "tmp/" &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[6].filter[0].object_size_less_than == 1024 &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[7].filter[0].tag[0].key == "keep" &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[7].filter[0].tag[0].value == "week"
    )
    error_message = "A single condition must go alone in the filter."
  }

  assert {
    condition = (
      aws_s3_bucket_lifecycle_configuration.this[0].rule[3].filter[0].and[0].prefix == "videos/" &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[3].filter[0].and[0].tags["team"] == "photos" &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[3].filter[0].and[0].object_size_greater_than == 10 &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[3].filter[0].and[0].object_size_less_than == 100
    )
    error_message = "Every condition of the rule must be inside and."
  }

  # The provider refuses an empty map there.
  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this[0].rule[5].filter[0].and[0].tags == null
    error_message = "A rule without tags must have none inside and."
  }
}

run "writes_each_action" {
  command = plan

  variables {
    versioning = { noncurrent_retention_days = 0 }
    lifecycle_rules = {
      backups = {
        prefix            = "backups/"
        transitions       = { GLACIER_IR = 0, DEEP_ARCHIVE = 180 }
        expire_after_days = 730
        noncurrent_versions = {
          transitions       = { STANDARD_IA = 1 }
          expire_after_days = 90
          keep_newest       = 5
        }
      }
    }
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this[0].rule[1].expiration[0].days == 730
    error_message = "The objects must expire after the given days."
  }

  assert {
    condition     = { for t in aws_s3_bucket_lifecycle_configuration.this[0].rule[1].transition : t.storage_class => t.days } == { GLACIER_IR = 0, DEEP_ARCHIVE = 180 }
    error_message = "The objects must move to each class after its days."
  }

  assert {
    condition = (
      aws_s3_bucket_lifecycle_configuration.this[0].rule[1].noncurrent_version_expiration[0].noncurrent_days == 90 &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[1].noncurrent_version_expiration[0].newer_noncurrent_versions == 5
    )
    error_message = "The old versions must expire after the given days, except the newest ones."
  }

  assert {
    condition     = { for t in aws_s3_bucket_lifecycle_configuration.this[0].rule[1].noncurrent_version_transition : t.storage_class => t.noncurrent_days } == { STANDARD_IA = 1 }
    error_message = "The old versions must move to each class after its days."
  }
}

run "has_only_the_actions_asked_for" {
  command = plan

  variables {
    lifecycle_rules = {
      old = { prefix = "db/", noncurrent_versions = { expire_after_days = 10 } }
    }
  }

  assert {
    condition = (
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[1].expiration) == 0 &&
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[1].transition) == 0 &&
      length(aws_s3_bucket_lifecycle_configuration.this[0].rule[1].noncurrent_version_transition) == 0 &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[1].noncurrent_version_expiration[0].newer_noncurrent_versions == null
    )
    error_message = "A rule for the old versions must leave the objects alone."
  }
}

run "turns_a_rule_off_without_removing_it" {
  command = plan

  variables {
    lifecycle_rules = {
      off = { enabled = false, prefix = "tmp/", expire_after_days = 1 }
      on  = { enabled = null, prefix = "logs/", expire_after_days = 1 }
    }
  }

  assert {
    condition = (
      aws_s3_bucket_lifecycle_configuration.this[0].rule[1].status == "Disabled" &&
      aws_s3_bucket_lifecycle_configuration.this[0].rule[2].status == "Enabled"
    )
    error_message = "A rule must stay in the bucket, disabled, and be enabled by default."
  }
}

run "writes_the_given_rules_without_the_one_of_the_module" {
  command = plan

  variables {
    versioning                       = { noncurrent_retention_days = 0 }
    incomplete_upload_retention_days = 0
    lifecycle_rules                  = { logs = { all_objects = true, expire_after_days = 90 } }
  }

  assert {
    condition     = join(" ", aws_s3_bucket_lifecycle_configuration.this[0].rule[*].id) == "logs"
    error_message = "The rules of the caller must not depend on the one of the module."
  }
}

run "refuses_a_fraction_of_a_day_for_the_old_versions" {
  command = plan

  variables {
    versioning = { noncurrent_retention_days = 1.5 }
  }

  expect_failures = [var.versioning]
}

run "refuses_a_negative_period_for_the_old_versions" {
  command = plan

  variables {
    versioning = { noncurrent_retention_days = -1 }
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

run "refuses_a_fraction_of_a_day_for_the_incomplete_uploads" {
  command = plan

  variables {
    incomplete_upload_retention_days = 1.5
  }

  expect_failures = [var.incomplete_upload_retention_days]
}

run "accepts_the_shortest_periods_that_aws_takes" {
  command = plan

  variables {
    versioning = { noncurrent_retention_days = 90 }
    lifecycle_rules = {
      cool = { prefix = "a/", transitions = { STANDARD_IA = 0, GLACIER_IR = 30, DEEP_ARCHIVE = 120 }, expire_after_days = 121 }
      tier = { all_objects = true, transitions = { INTELLIGENT_TIERING = 0 }, noncurrent_versions = { transitions = { ONEZONE_IA = 1 }, expire_after_days = 90 } }
      zone = { larger_than_bytes = 0, smaller_than_bytes = 1, transitions = { ONEZONE_IA = 0, GLACIER = 30 }, noncurrent_versions = { transitions = { GLACIER = 89 } } }
    }
  }

  assert {
    condition     = length(aws_s3_bucket_lifecycle_configuration.this[0].rule) == 4
    error_message = "The limits themselves must pass, with no wait before a class of infrequent access."
  }
}

# Terraform drops an attribute that the type does not have, without a word.
run "refuses_a_rule_that_does_not_say_which_objects_it_takes" {
  command = plan

  variables {
    lifecycle_rules = { oops = { prefx = "tmp/", expire_after_days = 1 } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_a_rule_for_every_object_with_a_condition" {
  command = plan

  variables {
    lifecycle_rules = { mixed = { all_objects = true, prefix = "tmp/", expire_after_days = 1 } }
  }

  expect_failures = [var.lifecycle_rules]
}

# It would take every object of the bucket.
run "refuses_an_empty_prefix" {
  command = plan

  variables {
    lifecycle_rules = { empty = { prefix = "", expire_after_days = 1 } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_a_rule_that_does_nothing" {
  command = plan

  variables {
    lifecycle_rules = { oops = { prefix = "tmp/", expires_after_days = 1 } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_expire_on_the_day_of_the_upload" {
  command = plan

  variables {
    lifecycle_rules = { logs = { prefix = "logs/", expire_after_days = 0 } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_a_fraction_of_a_day_for_the_old_versions_of_a_rule" {
  command = plan

  variables {
    lifecycle_rules = { logs = { prefix = "logs/", noncurrent_versions = { expire_after_days = 1.5 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_a_class_that_does_not_exist" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", transitions = { GLACIAR = 1 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_a_class_that_does_not_exist_for_the_old_versions" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", noncurrent_versions = { transitions = { STANDARD = 1 } } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_a_negative_day_of_transition" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", transitions = { GLACIER = -1 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_a_fraction_of_a_day_of_transition" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", transitions = { GLACIER_IR = 1.5 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_a_transition_without_days" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", transitions = { GLACIER = null } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_move_an_old_version_on_the_day_it_is_replaced" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", noncurrent_versions = { transitions = { GLACIER_IR = 0 } } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_move_an_old_version_after_a_fraction_of_a_day" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", noncurrent_versions = { transitions = { GLACIER_IR = 1.5 } } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_leave_an_infrequent_access_class_too_soon" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", transitions = { STANDARD_IA = 30, GLACIER_IR = 59 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_leave_an_archive_class_too_soon" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", transitions = { GLACIER_IR = 4, DEEP_ARCHIVE = 93 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_the_colder_class_first" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", transitions = { DEEP_ARCHIVE = 10, STANDARD_IA = 60 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_leave_a_class_too_soon_in_the_old_versions" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", noncurrent_versions = { transitions = { STANDARD_IA = 1, GLACIER = 30 } } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_go_from_one_zone_to_glacier_instant_retrieval" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", transitions = { ONEZONE_IA = 0, GLACIER_IR = 60 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_expire_on_the_day_of_the_last_transition" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", transitions = { GLACIER = 30 }, expire_after_days = 30 } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_expire_the_old_versions_on_the_day_of_the_last_transition" {
  command = plan

  variables {
    lifecycle_rules = { cool = { prefix = "a/", noncurrent_versions = { transitions = { GLACIER = 30 }, expire_after_days = 30 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_keep_the_newest_versions_without_a_period_for_the_others" {
  command = plan

  variables {
    versioning      = { noncurrent_retention_days = 0 }
    lifecycle_rules = { db = { prefix = "db/", expire_after_days = 1, noncurrent_versions = { keep_newest = 3 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_keep_more_than_100_versions" {
  command = plan

  variables {
    versioning      = { noncurrent_retention_days = 0 }
    lifecycle_rules = { db = { prefix = "db/", noncurrent_versions = { expire_after_days = 1, keep_newest = 101 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_keep_no_version" {
  command = plan

  variables {
    versioning      = { noncurrent_retention_days = 0 }
    lifecycle_rules = { db = { prefix = "db/", noncurrent_versions = { expire_after_days = 30, keep_newest = 0 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_keep_a_fraction_of_a_version" {
  command = plan

  variables {
    versioning      = { noncurrent_retention_days = 0 }
    lifecycle_rules = { db = { prefix = "db/", noncurrent_versions = { expire_after_days = 30, keep_newest = 1.5 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_sizes_that_no_object_has" {
  command = plan

  variables {
    lifecycle_rules = { odd = { larger_than_bytes = 10, smaller_than_bytes = 10, expire_after_days = 1 } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_a_negative_size" {
  command = plan

  variables {
    lifecycle_rules = { odd = { larger_than_bytes = -1, expire_after_days = 1 } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_a_fraction_of_a_byte_as_the_smallest_size" {
  command = plan

  variables {
    lifecycle_rules = { odd = { larger_than_bytes = 1.5, expire_after_days = 1 } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_a_fraction_of_a_byte_as_the_largest_size" {
  command = plan

  variables {
    lifecycle_rules = { odd = { smaller_than_bytes = 1.5, expire_after_days = 1 } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_a_rule_for_objects_smaller_than_nothing" {
  command = plan

  variables {
    lifecycle_rules = { odd = { smaller_than_bytes = 0, expire_after_days = 1 } }
  }

  expect_failures = [var.lifecycle_rules]
}

# Between two rules for the same version, S3 follows the shorter one.
run "refuses_to_keep_an_old_version_for_longer_than_the_module" {
  command = plan

  variables {
    lifecycle_rules = { db = { prefix = "db/", noncurrent_versions = { expire_after_days = 36 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_keep_the_newest_versions_that_the_module_deletes" {
  command = plan

  variables {
    lifecycle_rules = { db = { prefix = "db/", noncurrent_versions = { expire_after_days = 30, keep_newest = 3 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_to_move_an_old_version_that_the_module_has_deleted" {
  command = plan

  variables {
    lifecycle_rules = { db = { prefix = "db/", noncurrent_versions = { transitions = { GLACIER = 35 } } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "refuses_the_name_of_the_rule_of_the_module" {
  command = plan

  variables {
    lifecycle_rules = { defaults = { all_objects = true, expire_after_days = 1 } }
  }

  expect_failures = [var.lifecycle_rules]
}

# Turning versioning off leaves the rule of the module on.
run "refuses_to_keep_an_old_version_for_longer_than_the_module_without_versioning" {
  command = plan

  variables {
    versioning      = { enabled = false }
    lifecycle_rules = { db = { prefix = "db/", noncurrent_versions = { expire_after_days = 90 } } }
  }

  expect_failures = [var.lifecycle_rules]
}

run "accepts_a_longer_period_in_a_rule_that_is_off" {
  command = plan

  variables {
    lifecycle_rules = { db = { enabled = false, prefix = "db/", noncurrent_versions = { expire_after_days = 90 } } }
  }

  assert {
    condition     = aws_s3_bucket_lifecycle_configuration.this[0].rule[1].status == "Disabled"
    error_message = "A rule that is off deletes nothing, so its period must not matter."
  }
}
