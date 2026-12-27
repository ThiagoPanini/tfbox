mock_provider "aws" {}

variables {
  name = "photos"
}

run "replicates_nothing_by_default" {
  command = plan

  assert {
    condition     = length(aws_s3_bucket_replication_configuration.this) == 0
    error_message = "Replication must only come on request."
  }
}

run "replicates_every_new_object" {
  command = plan

  variables {
    replication = {
      role_arn = "arn:aws:iam::123456789012:role/replication"
      rules    = { copy = { bucket_arn = "arn:aws:s3:::copy" } }
    }
  }

  assert {
    condition = (
      aws_s3_bucket_replication_configuration.this[0].role == "arn:aws:iam::123456789012:role/replication" &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].id == "copy" &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].status == "Enabled" &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].filter[0].prefix == "" &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].bucket == "arn:aws:s3:::copy"
    )
    error_message = "The rule must copy the whole bucket to the given one, with the given role."
  }

  assert {
    condition = (
      aws_s3_bucket_replication_configuration.this[0].rule[0].delete_marker_replication[0].status == "Disabled" &&
      length(aws_s3_bucket_replication_configuration.this[0].rule[0].source_selection_criteria) == 0 &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].storage_class == null &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].account == null &&
      length(aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].access_control_translation) == 0 &&
      length(aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].encryption_configuration) == 0 &&
      length(aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].replication_time) == 0 &&
      length(aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].metrics) == 0
    )
    error_message = "A deletion must not reach the copy, and what is charged apart must be off."
  }
}

run "takes_every_option_of_a_replication_rule" {
  command = plan

  variables {
    replication = {
      role_arn = "arn:aws:iam::123456789012:role/replication"
      rules = {
        reports = {
          bucket_arn     = "arn:aws:s3:::copy"
          prefix         = "reports/"
          storage_class  = "GLACIER_IR"
          delete_markers = true
          time_control   = true
        }
      }
    }
  }

  assert {
    condition = (
      aws_s3_bucket_replication_configuration.this[0].rule[0].filter[0].prefix == "reports/" &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].storage_class == "GLACIER_IR" &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].delete_marker_replication[0].status == "Enabled"
    )
    error_message = "The rule must have the given prefix and class, and carry the deletions."
  }

  assert {
    condition = (
      aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].replication_time[0].status == "Enabled" &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].replication_time[0].time[0].minutes == 15 &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].metrics[0].status == "Enabled" &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].metrics[0].event_threshold[0].minutes == 15
    )
    error_message = "The 15 minutes and the metrics that measure them must come together."
  }
}

run "gives_the_last_rule_by_name_the_highest_priority" {
  command = plan

  variables {
    replication = {
      role_arn = "arn:aws:iam::123456789012:role/replication"
      rules = {
        reports = { bucket_arn = "arn:aws:s3:::copy", prefix = "reports/" }
        all     = { bucket_arn = "arn:aws:s3:::copy" }
      }
    }
  }

  assert {
    condition     = jsonencode({ for rule in aws_s3_bucket_replication_configuration.this[0].rule : rule.id => rule.priority }) == jsonencode({ all = 0, reports = 1 })
    error_message = "The priority must follow the names of the rules."
  }
}

# Out of the real apply: it needs a KMS key, which the test role cannot create (security boundary).
run "replicates_the_objects_encrypted_with_a_kms_key" {
  command = plan

  variables {
    encryption = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" }
    replication = {
      role_arn = "arn:aws:iam::123456789012:role/replication"
      rules = {
        copy = {
          bucket_arn  = "arn:aws:s3:::copy"
          kms_key_arn = "arn:aws:kms:us-west-2:123456789012:key/66666666-7777-8888-9999-000000000000"
        }
      }
    }
  }

  assert {
    condition = (
      aws_s3_bucket_replication_configuration.this[0].rule[0].source_selection_criteria[0].sse_kms_encrypted_objects[0].status == "Enabled" &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].encryption_configuration[0].replica_kms_key_id == "arn:aws:kms:us-west-2:123456789012:key/66666666-7777-8888-9999-000000000000"
    )
    error_message = "The rule must include the encrypted objects, and encrypt the copies with the given key."
  }
}

# Out of the real apply: the test role only reaches its own account and region (security boundary).
run "gives_the_copies_to_the_account_of_the_other_bucket" {
  command = plan

  variables {
    replication = {
      role_arn = "arn:aws:iam::123456789012:role/replication"
      rules    = { copy = { bucket_arn = "arn:aws:s3:::copy", account_id = "210987654321" } }
    }
  }

  assert {
    condition = (
      aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].account == "210987654321" &&
      aws_s3_bucket_replication_configuration.this[0].rule[0].destination[0].access_control_translation[0].owner == "Destination"
    )
    error_message = "The copies must belong to the account of the other bucket."
  }
}

run "refuses_replication_without_versioning" {
  command = plan

  variables {
    versioning = { enabled = false }
    replication = {
      role_arn = "arn:aws:iam::123456789012:role/replication"
      rules    = { copy = { bucket_arn = "arn:aws:s3:::copy" } }
    }
  }

  expect_failures = [var.replication]
}

run "refuses_replication_without_a_rule" {
  command = plan

  variables {
    replication = {
      role_arn = "arn:aws:iam::123456789012:role/replication"
      rules    = {}
    }
  }

  expect_failures = [var.replication]
}

run "refuses_a_copy_to_something_that_is_not_the_arn_of_a_bucket" {
  command = plan

  variables {
    replication = {
      role_arn = "arn:aws:iam::123456789012:role/replication"
      rules    = { copy = { bucket_arn = "copy" } }
    }
  }

  expect_failures = [var.replication]
}

run "refuses_replication_that_would_skip_the_objects_encrypted_with_a_kms_key" {
  command = plan

  variables {
    encryption = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" }
    replication = {
      role_arn = "arn:aws:iam::123456789012:role/replication"
      rules    = { copy = { bucket_arn = "arn:aws:s3:::copy" } }
    }
  }

  expect_failures = [var.replication]
}
