mock_provider "aws" {}

variables {
  name          = "orders"
  partition_key = { name = "customer_id" }
}

run "creates_only_an_on_demand_table_by_default" {
  command = plan

  assert {
    condition     = aws_dynamodb_table.this.name == "orders"
    error_message = "The table must have the given name."
  }

  assert {
    condition     = aws_dynamodb_table.this.billing_mode == "PAY_PER_REQUEST"
    error_message = "The default must be billing per request."
  }

  assert {
    condition     = aws_dynamodb_table.this.hash_key == "customer_id" && aws_dynamodb_table.this.range_key == null
    error_message = "The key must be only the partition key by default."
  }

  assert {
    condition     = aws_dynamodb_table.this.attribute == toset([{ name = "customer_id", type = "S" }])
    error_message = "The partition key must be a string by default."
  }

  assert {
    condition     = !aws_dynamodb_table.this.stream_enabled && output.stream_arn == null
    error_message = "No stream is expected by default."
  }

  assert {
    condition     = length(aws_dynamodb_resource_policy.this) == 0
    error_message = "No access policy is expected by default."
  }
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

# The simulated provider never returns an index that the code does not declare, not even with an override. So the
# refusal of the last index cannot be seen here: these runs only prove that it does not reach a right map.
run "indexes_the_table_only_on_request" {
  command = plan

  assert {
    condition     = length(aws_dynamodb_table.this.global_secondary_index) == 0
    error_message = "No index is expected by default."
  }

  assert {
    condition     = length(output.index_arns) == 0
    error_message = "Without an index, the map of ARNs must be empty, and not null."
  }
}

run "indexes_the_table_by_another_key" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = { partition_keys = [{ name = "email" }] }
    }
  }

  override_resource {
    target          = aws_dynamodb_table.this
    override_during = plan
    values = {
      arn = "arn:aws:dynamodb:ca-central-1:123456789012:table/orders"
    }
  }

  assert {
    condition = [for index in aws_dynamodb_table.this.global_secondary_index : [index.name, index.key_schema]] == [
      ["by_email", tolist([{ attribute_name = "email", key_type = "HASH" }])],
    ]
    error_message = "The table must have an index with the given name and only the given key."
  }

  assert {
    condition = aws_dynamodb_table.this.attribute == toset([
      { name = "customer_id", type = "S" },
      { name = "email", type = "S" },
    ])
    error_message = "The key of the index must be defined, as a string by default."
  }

  assert {
    condition     = output.index_arns == { by_email = "arn:aws:dynamodb:ca-central-1:123456789012:table/orders/index/by_email" }
    error_message = "The ARN of the index must be under its name."
  }
}

run "takes_several_attributes_in_each_part_of_the_key_of_an_index" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_place = {
        partition_keys = [{ name = "country" }, { name = "city" }]
        sort_keys      = [{ name = "status" }, { name = "created_at", type = "N" }]
      }
    }
  }

  # DynamoDB queries the sort keys from left to right, so the order is part of the key.
  assert {
    condition = one(aws_dynamodb_table.this.global_secondary_index).key_schema == tolist([
      { attribute_name = "country", key_type = "HASH" },
      { attribute_name = "city", key_type = "HASH" },
      { attribute_name = "status", key_type = "RANGE" },
      { attribute_name = "created_at", key_type = "RANGE" },
    ])
    error_message = "The key of the index must have every attribute, in the given order."
  }

  assert {
    condition = aws_dynamodb_table.this.attribute == toset([
      { name = "customer_id", type = "S" },
      { name = "country", type = "S" },
      { name = "city", type = "S" },
      { name = "status", type = "S" },
      { name = "created_at", type = "N" },
    ])
    error_message = "Every attribute of the key must be defined with the given type."
  }
}

run "defines_once_an_attribute_that_several_keys_use" {
  command = plan

  variables {
    sort_key = { name = "created_at", type = "N" }
    global_secondary_indexes = {
      by_date = {
        partition_keys = [{ name = "created_at", type = "N" }]
        sort_keys      = [{ name = "customer_id" }]
      }
      by_status = {
        partition_keys = [{ name = "status" }]
        sort_keys      = [{ name = "created_at", type = "N" }]
      }
    }
  }

  assert {
    condition     = toset([for index in aws_dynamodb_table.this.global_secondary_index : index.name]) == toset(["by_date", "by_status"])
    error_message = "The table must have every given index."
  }

  assert {
    condition = aws_dynamodb_table.this.attribute == toset([
      { name = "customer_id", type = "S" },
      { name = "created_at", type = "N" },
      { name = "status", type = "S" },
    ])
    error_message = "Each key attribute must be defined once, and nothing else."
  }

  assert {
    condition     = toset(keys(output.index_arns)) == toset(["by_date", "by_status"])
    error_message = "Every index must have its ARN in the output."
  }
}

run "projects_every_attribute_into_an_index_by_default" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = { partition_keys = [{ name = "email" }] }
    }
  }

  assert {
    condition = (
      one(aws_dynamodb_table.this.global_secondary_index).projection_type == "ALL" &&
      length(one(aws_dynamodb_table.this.global_secondary_index).non_key_attributes) == 0
    )
    error_message = "A query to the index must return the whole item by default."
  }
}

run "projects_only_the_keys_into_an_index" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = {
        partition_keys  = [{ name = "email" }]
        projection_type = "KEYS_ONLY"
      }
    }
  }

  assert {
    condition = (
      one(aws_dynamodb_table.this.global_secondary_index).projection_type == "KEYS_ONLY" &&
      length(one(aws_dynamodb_table.this.global_secondary_index).non_key_attributes) == 0
    )
    error_message = "The index must have only the keys."
  }
}

run "projects_the_given_attributes_into_an_index" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = {
        partition_keys     = [{ name = "email" }]
        projection_type    = "INCLUDE"
        non_key_attributes = ["total", "currency"]
      }
    }
  }

  assert {
    condition = (
      one(aws_dynamodb_table.this.global_secondary_index).projection_type == "INCLUDE" &&
      one(aws_dynamodb_table.this.global_secondary_index).non_key_attributes == toset(["total", "currency"])
    )
    error_message = "The index must have the given attributes, besides the keys."
  }
}

run "adds_a_sort_key" {
  command = plan

  variables {
    partition_key = { name = "device", type = "B" }
    sort_key      = { name = "read_at", type = "N" }
  }

  assert {
    condition     = aws_dynamodb_table.this.hash_key == "device" && aws_dynamodb_table.this.range_key == "read_at"
    error_message = "The key must have the given partition and sort keys."
  }

  assert {
    condition = aws_dynamodb_table.this.attribute == toset([
      { name = "device", type = "B" },
      { name = "read_at", type = "N" },
    ])
    error_message = "Both key attributes must be defined with the given types, and nothing else."
  }
}

run "provisions_the_given_capacity" {
  command = plan

  variables {
    provisioned_capacity = { read_units = 5, write_units = 1 }
  }

  assert {
    condition = (
      aws_dynamodb_table.this.billing_mode == "PROVISIONED" &&
      aws_dynamodb_table.this.read_capacity == 5 &&
      aws_dynamodb_table.this.write_capacity == 1
    )
    error_message = "The table must be billed by the given capacity."
  }
}

run "provisions_the_capacity_of_each_index" {
  command = plan

  variables {
    provisioned_capacity = { read_units = 5, write_units = 1 }
    global_secondary_indexes = {
      by_email = {
        partition_keys       = [{ name = "email" }]
        provisioned_capacity = { read_units = 3, write_units = 2 }
      }
      by_status = {
        partition_keys       = [{ name = "status" }]
        provisioned_capacity = { read_units = 1, write_units = 4 }
      }
    }
  }

  assert {
    condition = {
      for index in aws_dynamodb_table.this.global_secondary_index : index.name => [index.read_capacity, index.write_capacity]
      } == {
      by_email  = [3, 2]
      by_status = [1, 4]
    }
    error_message = "Each index must have its own capacity, and not the one of the table."
  }
}

run "streams_the_changes_of_the_items" {
  command = plan

  variables {
    stream = { view_type = "NEW_AND_OLD_IMAGES" }
  }

  override_resource {
    target          = aws_dynamodb_table.this
    override_during = plan
    values = {
      arn        = "arn:aws:dynamodb:ca-central-1:123456789012:table/orders"
      id         = "orders"
      stream_arn = "arn:aws:dynamodb:ca-central-1:123456789012:table/orders/stream/2026-01-01T00:00:00.000"
    }
  }

  assert {
    condition     = aws_dynamodb_table.this.stream_enabled && aws_dynamodb_table.this.stream_view_type == "NEW_AND_OLD_IMAGES"
    error_message = "The table must have a stream with the given view type."
  }

  assert {
    condition = (
      output.name == "orders" &&
      output.arn == "arn:aws:dynamodb:ca-central-1:123456789012:table/orders" &&
      output.id == "orders" &&
      output.stream_arn == "arn:aws:dynamodb:ca-central-1:123456789012:table/orders/stream/2026-01-01T00:00:00.000"
    )
    error_message = "The outputs must identify the table and its stream."
  }
}

run "tags_the_table" {
  command = plan

  variables {
    tags = { team = "orders" }
  }

  assert {
    condition     = aws_dynamodb_table.this.tags == tomap({ team = "orders" })
    error_message = "The table must have the given tags."
  }
}

run "null_takes_the_defaults" {
  command = plan

  variables {
    deletion_protection      = null
    point_in_time_recovery   = null
    global_secondary_indexes = null
  }

  assert {
    condition     = aws_dynamodb_table.this.deletion_protection_enabled
    error_message = "A null must not let the table be deleted."
  }

  assert {
    condition = (
      aws_dynamodb_table.this.point_in_time_recovery[0].enabled &&
      aws_dynamodb_table.this.point_in_time_recovery[0].recovery_period_in_days == 35
    )
    error_message = "A null must not turn the backup off or shorten its period."
  }

  assert {
    condition     = length(output.index_arns) == 0
    error_message = "A null must be the same as no index."
  }
}

run "accepts_a_name_of_255_characters" {
  command = plan

  variables {
    name = join("", [for _ in range(255) : "x"])
  }

  assert {
    condition     = length(aws_dynamodb_table.this.name) == 255
    error_message = "The table must accept the longest name DynamoDB allows."
  }
}

run "accepts_the_longest_index_key" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_place = {
        partition_keys = [for number in range(4) : { name = "partition_${number}" }]
        sort_keys      = [for number in range(4) : { name = "sort_${number}" }]
      }
    }
  }

  assert {
    condition     = length(one(aws_dynamodb_table.this.global_secondary_index).key_schema) == 8
    error_message = "An index must accept 4 attributes in each part of its key."
  }
}

run "accepts_100_projected_attributes" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = {
        partition_keys     = [{ name = "email" }]
        projection_type    = "INCLUDE"
        non_key_attributes = [for number in range(100) : "attribute_${number}"]
      }
    }
  }

  assert {
    condition     = length(one(aws_dynamodb_table.this.global_secondary_index).non_key_attributes) == 100
    error_message = "The indexes must accept as many projected attributes as DynamoDB allows."
  }
}

run "rejects_a_name_with_a_space" {
  command = plan

  variables {
    name = "customer orders"
  }

  expect_failures = [var.name]
}

run "rejects_a_name_of_256_characters" {
  command = plan

  variables {
    name = join("", [for _ in range(256) : "x"])
  }

  expect_failures = [var.name]
}

run "rejects_an_empty_partition_key_name" {
  command = plan

  variables {
    partition_key = { name = "" }
  }

  expect_failures = [var.partition_key]
}

run "rejects_an_unknown_partition_key_type" {
  command = plan

  variables {
    partition_key = { name = "customer_id", type = "string" }
  }

  expect_failures = [var.partition_key]
}

run "rejects_an_empty_sort_key_name" {
  command = plan

  variables {
    sort_key = { name = "" }
  }

  expect_failures = [var.sort_key]
}

run "rejects_a_sort_key_equal_to_the_partition_key" {
  command = plan

  variables {
    sort_key = { name = "customer_id" }
  }

  expect_failures = [var.sort_key]
}

run "rejects_an_unknown_sort_key_type" {
  command = plan

  variables {
    sort_key = { name = "created_at", type = "BOOL" }
  }

  expect_failures = [var.sort_key]
}

run "rejects_provisioned_capacity_without_read_units" {
  command = plan

  variables {
    provisioned_capacity = { read_units = 0, write_units = 1 }
  }

  expect_failures = [var.provisioned_capacity]
}

run "rejects_provisioned_capacity_without_write_units" {
  command = plan

  variables {
    provisioned_capacity = { read_units = 1, write_units = 0 }
  }

  expect_failures = [var.provisioned_capacity]
}

run "rejects_an_index_name_with_a_space" {
  command = plan

  variables {
    global_secondary_indexes = {
      "by email" = { partition_keys = [{ name = "email" }] }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_index_without_a_partition_key" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = { partition_keys = [] }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_index_with_a_null_partition_key" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = { partition_keys = null }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_index_with_5_partition_keys" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_place = { partition_keys = [for number in range(5) : { name = "partition_${number}" }] }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_index_with_5_sort_keys" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_place = {
        partition_keys = [{ name = "country" }]
        sort_keys      = [for number in range(5) : { name = "sort_${number}" }]
      }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_empty_index_key_name" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = {
        partition_keys = [{ name = "email" }]
        sort_keys      = [{ name = "" }]
      }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_a_null_index_key_name" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = { partition_keys = [{ name = null }] }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_unknown_index_key_type" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = { partition_keys = [{ name = "email", type = "string" }] }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_index_key_with_another_type_than_in_the_table" {
  command = plan

  variables {
    sort_key = { name = "created_at", type = "N" }
    global_secondary_indexes = {
      by_date = { partition_keys = [{ name = "created_at" }] }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_a_key_with_two_types_in_two_indexes" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_date = { partition_keys = [{ name = "created_at", type = "N" }] }
      by_email = {
        partition_keys = [{ name = "email" }]
        sort_keys      = [{ name = "created_at" }]
      }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_unknown_projection_type" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = {
        partition_keys  = [{ name = "email" }]
        projection_type = "NONE"
      }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_include_projection_without_attributes" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = {
        partition_keys  = [{ name = "email" }]
        projection_type = "INCLUDE"
      }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_projected_attributes_without_an_include_projection" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = {
        partition_keys     = [{ name = "email" }]
        non_key_attributes = ["total"]
      }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_101_projected_attributes_in_all_indexes" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = {
        partition_keys     = [{ name = "email" }]
        projection_type    = "INCLUDE"
        non_key_attributes = [for number in range(51) : "attribute_${number}"]
      }
      by_status = {
        partition_keys     = [{ name = "status" }]
        projection_type    = "INCLUDE"
        non_key_attributes = [for number in range(50) : "attribute_${number}"]
      }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_index_without_capacity_in_a_provisioned_table" {
  command = plan

  variables {
    provisioned_capacity = { read_units = 1, write_units = 1 }
    global_secondary_indexes = {
      by_email = { partition_keys = [{ name = "email" }] }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_index_with_capacity_in_a_table_paid_per_request" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = {
        partition_keys       = [{ name = "email" }]
        provisioned_capacity = { read_units = 1, write_units = 1 }
      }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_index_without_read_units" {
  command = plan

  variables {
    provisioned_capacity = { read_units = 1, write_units = 1 }
    global_secondary_indexes = {
      by_email = {
        partition_keys       = [{ name = "email" }]
        provisioned_capacity = { read_units = 0, write_units = 1 }
      }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_index_without_write_units" {
  command = plan

  variables {
    provisioned_capacity = { read_units = 1, write_units = 1 }
    global_secondary_indexes = {
      by_email = {
        partition_keys       = [{ name = "email" }]
        provisioned_capacity = { read_units = 1, write_units = 0 }
      }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_an_unknown_stream_view_type" {
  command = plan

  variables {
    stream = { view_type = "ALL" }
  }

  expect_failures = [var.stream]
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
