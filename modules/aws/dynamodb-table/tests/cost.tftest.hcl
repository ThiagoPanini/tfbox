mock_provider "aws" {}

variables {
  name          = "orders"
  partition_key = { name = "customer_id" }
}

run "expires_no_item_by_default" {
  command = plan

  # Without the block, the provider leaves on a TTL that was on, and AWS goes on deleting items.
  assert {
    condition = (
      length(aws_dynamodb_table.this.ttl) == 1 &&
      aws_dynamodb_table.this.ttl[0].enabled == false &&
      aws_dynamodb_table.this.ttl[0].attribute_name == null
    )
    error_message = "The module must send the TTL as disabled, and not leave it out."
  }
}

run "expires_the_items_by_the_given_attribute" {
  command = plan

  variables {
    ttl = { attribute_name = "expires_at" }
  }

  assert {
    condition     = aws_dynamodb_table.this.ttl[0].enabled && aws_dynamodb_table.this.ttl[0].attribute_name == "expires_at"
    error_message = "AWS must delete the items by the given attribute."
  }

  assert {
    condition     = aws_dynamodb_table.this.attribute == toset([{ name = "customer_id", type = "S" }])
    error_message = "The attribute of the TTL is not a key, so it must not be defined."
  }
}

run "turns_the_ttl_off_with_the_name_of_its_attribute" {
  command = plan

  variables {
    ttl = { attribute_name = "expires_at", enabled = false }
  }

  # AWS only turns the TTL off when it gets the name of the attribute.
  assert {
    condition     = aws_dynamodb_table.this.ttl[0].enabled == false && aws_dynamodb_table.this.ttl[0].attribute_name == "expires_at"
    error_message = "The TTL must be sent as disabled, with its attribute."
  }
}

run "expires_the_items_by_a_key_of_type_number" {
  command = plan

  variables {
    sort_key = { name = "expires_at", type = "N" }
    global_secondary_indexes = {
      by_expiration = { partition_keys = [{ name = "status" }], sort_keys = [{ name = "expires_at", type = "N" }] }
    }
    ttl = { attribute_name = "expires_at" }
  }

  assert {
    condition     = aws_dynamodb_table.this.ttl[0].enabled && aws_dynamodb_table.this.ttl[0].attribute_name == "expires_at"
    error_message = "A key of type number must be accepted as the attribute of the TTL."
  }
}

# DynamoDB expires no item by such a key, but the TTL may have been turned on outside Terraform.
run "turns_off_a_ttl_by_a_key_that_is_not_a_number" {
  command = plan

  variables {
    ttl = { attribute_name = "customer_id", enabled = false }
  }

  assert {
    condition     = aws_dynamodb_table.this.ttl[0].enabled == false && aws_dynamodb_table.this.ttl[0].attribute_name == "customer_id"
    error_message = "The type of the key must not stop the TTL from being turned off."
  }
}

run "accepts_a_ttl_attribute_of_255_characters" {
  command = plan

  variables {
    ttl = { attribute_name = join("", [for _ in range(255) : "x"]) }
  }

  assert {
    condition     = length(aws_dynamodb_table.this.ttl[0].attribute_name) == 255
    error_message = "The TTL must accept the longest attribute name DynamoDB allows."
  }
}

run "rejects_an_empty_ttl_attribute" {
  command = plan

  variables {
    ttl = { attribute_name = "" }
  }

  expect_failures = [var.ttl]
}

run "rejects_a_null_ttl_attribute" {
  command = plan

  variables {
    ttl = { attribute_name = null }
  }

  expect_failures = [var.ttl]
}

run "rejects_a_ttl_attribute_of_256_characters" {
  command = plan

  variables {
    ttl = { attribute_name = join("", [for _ in range(256) : "x"]) }
  }

  expect_failures = [var.ttl]
}

run "rejects_a_ttl_by_a_partition_key_of_another_type" {
  command = plan

  variables {
    ttl = { attribute_name = "customer_id" }
  }

  expect_failures = [var.ttl]
}

run "rejects_a_ttl_by_a_sort_key_of_another_type" {
  command = plan

  variables {
    sort_key = { name = "expires_at" }
    ttl      = { attribute_name = "expires_at" }
  }

  expect_failures = [var.ttl]
}

run "rejects_a_ttl_by_the_key_of_an_index_of_another_type" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_status     = { partition_keys = [{ name = "status" }] }
      by_expiration = { partition_keys = [{ name = "status" }], sort_keys = [{ name = "expires_at", type = "B" }] }
    }
    ttl = { attribute_name = "expires_at" }
  }

  expect_failures = [var.ttl]
}

run "sends_no_limit_by_default" {
  command = plan

  # AWS refuses -1 in a table that it is creating.
  assert {
    condition     = length(aws_dynamodb_table.this.on_demand_throughput) == 0
    error_message = "A table without limits must have no limit block."
  }
}

run "limits_the_reads_and_the_writes_of_the_table" {
  command = plan

  variables {
    on_demand_limits = { read_units = 100, write_units = 20 }
  }

  assert {
    condition = [for limits in aws_dynamodb_table.this.on_demand_throughput : [limits.max_read_request_units, limits.max_write_request_units]] == [
      [100, 20],
    ]
    error_message = "The table must have the given limits."
  }
}

run "limits_only_the_reads_of_the_table" {
  command = plan

  variables {
    on_demand_limits = { read_units = 1 }
  }

  # The provider does not send the 0, which is how the state shows a side without a limit.
  assert {
    condition = [for limits in aws_dynamodb_table.this.on_demand_throughput : [limits.max_read_request_units, limits.max_write_request_units]] == [
      [1, 0],
    ]
    error_message = "The table must have the given read limit, and 0 for the writes."
  }
}

run "limits_only_the_writes_of_the_table" {
  command = plan

  variables {
    on_demand_limits = { write_units = 1 }
  }

  assert {
    condition = [for limits in aws_dynamodb_table.this.on_demand_throughput : [limits.max_read_request_units, limits.max_write_request_units]] == [
      [0, 1],
    ]
    error_message = "The table must have the given write limit, and 0 for the reads."
  }
}

# Left out of the real apply because of the exclusion: AWS only accepts -1 over a limit that exists, and each
# example is applied once.
run "lifts_the_limits_of_the_table" {
  command = plan

  variables {
    on_demand_limits = { read_units = -1, write_units = -1 }
  }

  assert {
    condition = [for limits in aws_dynamodb_table.this.on_demand_throughput : [limits.max_read_request_units, limits.max_write_request_units]] == [
      [-1, -1],
    ]
    error_message = "The module must send the -1, because AWS keeps a limit that is left out."
  }
}

run "sends_no_limit_with_provisioned_capacity" {
  command = plan

  variables {
    provisioned_capacity = { read_units = 5, write_units = 1 }
  }

  assert {
    condition     = length(aws_dynamodb_table.this.on_demand_throughput) == 0
    error_message = "A table with provisioned capacity must have no limit block, because AWS refuses it."
  }
}

run "rejects_a_read_limit_of_0" {
  command = plan

  variables {
    on_demand_limits = { read_units = 0 }
  }

  expect_failures = [var.on_demand_limits]
}

run "rejects_a_write_limit_of_0" {
  command = plan

  variables {
    on_demand_limits = { write_units = 0 }
  }

  expect_failures = [var.on_demand_limits]
}

run "rejects_a_read_limit_with_a_fraction" {
  command = plan

  variables {
    on_demand_limits = { read_units = 1.5 }
  }

  expect_failures = [var.on_demand_limits]
}

run "rejects_a_write_limit_with_a_fraction" {
  command = plan

  variables {
    on_demand_limits = { write_units = 1.5 }
  }

  expect_failures = [var.on_demand_limits]
}

run "rejects_a_read_limit_with_provisioned_capacity" {
  command = plan

  variables {
    provisioned_capacity = { read_units = 5, write_units = 1 }
    on_demand_limits     = { read_units = 5 }
  }

  expect_failures = [var.on_demand_limits]
}

run "rejects_a_write_limit_with_provisioned_capacity" {
  command = plan

  variables {
    provisioned_capacity = { read_units = 5, write_units = 1 }
    on_demand_limits     = { write_units = -1 }
  }

  expect_failures = [var.on_demand_limits]
}

run "sends_no_limit_to_an_index_without_one" {
  command = plan

  variables {
    on_demand_limits         = { write_units = 20 }
    global_secondary_indexes = { by_email = { partition_keys = [{ name = "email" }] } }
  }

  # -1 would show a difference in every plan.
  assert {
    condition     = length(one(aws_dynamodb_table.this.global_secondary_index).on_demand_throughput) == 0
    error_message = "The index must not take the write limit of the table, and must have no limit block."
  }
}

run "limits_the_reads_of_an_index_as_those_of_the_table" {
  command = plan

  variables {
    on_demand_limits         = { read_units = 100, write_units = 20 }
    global_secondary_indexes = { by_email = { partition_keys = [{ name = "email" }] } }
  }

  assert {
    condition = [for limits in one(aws_dynamodb_table.this.global_secondary_index).on_demand_throughput : [limits.max_read_request_units, limits.max_write_request_units]] == [
      [100, 0],
    ]
    error_message = "The index must take the read limit of the table, and 0 for the writes."
  }
}

run "limits_an_index_apart_from_the_table" {
  command = plan

  variables {
    on_demand_limits = { read_units = 100, write_units = 20 }
    global_secondary_indexes = {
      by_email  = { partition_keys = [{ name = "email" }], on_demand_limits = { read_units = 5, write_units = 40 } }
      by_status = { partition_keys = [{ name = "status" }], on_demand_limits = { write_units = 1 } }
    }
  }

  assert {
    condition = {
      for index in aws_dynamodb_table.this.global_secondary_index : index.name => [
        for limits in index.on_demand_throughput : [limits.max_read_request_units, limits.max_write_request_units]
      ]
      } == {
      by_email  = [[5, 40]]
      by_status = [[100, 1]]
    }
    error_message = "Each index must have its own limits, and take from the table only the read limit it does not have."
  }
}

run "limits_only_one_side_of_an_index" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email  = { partition_keys = [{ name = "email" }], on_demand_limits = { read_units = 1 } }
      by_status = { partition_keys = [{ name = "status" }], on_demand_limits = { write_units = 1 } }
    }
  }

  assert {
    condition = {
      for index in aws_dynamodb_table.this.global_secondary_index : index.name => [
        for limits in index.on_demand_throughput : [limits.max_read_request_units, limits.max_write_request_units]
      ]
      } == {
      by_email  = [[1, 0]]
      by_status = [[0, 1]]
    }
    error_message = "The side of an index without a limit must be 0, because -1 or null would show a difference in every plan."
  }
}

# Left out of the real apply because of the exclusion, as in the table: -1 is only for a limit that exists.
run "lifts_the_limits_of_an_index" {
  command = plan

  variables {
    on_demand_limits = { read_units = -1 }
    global_secondary_indexes = {
      by_email  = { partition_keys = [{ name = "email" }] }
      by_status = { partition_keys = [{ name = "status" }], on_demand_limits = { read_units = 5, write_units = -1 } }
      by_total  = { partition_keys = [{ name = "total" }], on_demand_limits = { read_units = -1, write_units = -1 } }
    }
  }

  assert {
    condition = {
      for index in aws_dynamodb_table.this.global_secondary_index : index.name => [
        for limits in index.on_demand_throughput : [limits.max_read_request_units, limits.max_write_request_units]
      ]
      } == {
      by_email  = [[-1, 0]]
      by_status = [[5, -1]]
      by_total  = [[-1, -1]]
    }
    error_message = "The module must send the -1 of an index, its own or the one of the table, and not leave it out."
  }
}

run "rejects_a_read_limit_of_0_in_an_index" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = { partition_keys = [{ name = "email" }], on_demand_limits = { read_units = 0 } }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_a_write_limit_of_0_in_an_index" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = { partition_keys = [{ name = "email" }], on_demand_limits = { write_units = 0 } }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_a_read_limit_with_a_fraction_in_an_index" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = { partition_keys = [{ name = "email" }], on_demand_limits = { read_units = 1.5 } }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_a_write_limit_with_a_fraction_in_an_index" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = { partition_keys = [{ name = "email" }], on_demand_limits = { write_units = 1.5 } }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_the_limits_of_an_index_with_provisioned_capacity" {
  command = plan

  variables {
    provisioned_capacity = { read_units = 5, write_units = 1 }
    global_secondary_indexes = {
      by_email = {
        partition_keys       = [{ name = "email" }]
        provisioned_capacity = { read_units = 1, write_units = 1 }
        on_demand_limits     = { read_units = 5 }
      }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "rejects_the_write_limit_of_an_index_with_provisioned_capacity" {
  command = plan

  variables {
    provisioned_capacity = { read_units = 5, write_units = 1 }
    global_secondary_indexes = {
      by_email = {
        partition_keys       = [{ name = "email" }]
        provisioned_capacity = { read_units = 1, write_units = 1 }
        on_demand_limits     = { write_units = 5 }
      }
    }
  }

  expect_failures = [var.global_secondary_indexes]
}

run "stores_the_table_in_the_standard_class_by_default" {
  command = plan

  assert {
    condition     = aws_dynamodb_table.this.table_class == "STANDARD"
    error_message = "The default must be the standard class, where a request costs less."
  }
}

run "stores_the_table_in_the_infrequent_access_class" {
  command = plan

  variables {
    table_class = "STANDARD_INFREQUENT_ACCESS"
  }

  assert {
    condition     = aws_dynamodb_table.this.table_class == "STANDARD_INFREQUENT_ACCESS"
    error_message = "The table must have the given class."
  }
}

run "rejects_an_unknown_table_class" {
  command = plan

  variables {
    table_class = "INFREQUENT_ACCESS"
  }

  expect_failures = [var.table_class]
}
