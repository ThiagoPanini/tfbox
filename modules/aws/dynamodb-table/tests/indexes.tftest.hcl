mock_provider "aws" {}

variables {
  name          = "orders"
  partition_key = { name = "customer_id" }
}

# The simulated provider never returns an index that the code does not declare, not even with an override. So the
# refusal of the last index is proven in plans.py: these runs only prove that it does not reach a right map.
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

run "rejects_an_index_key_name_of_256_characters" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = {
        partition_keys = [{ name = "email" }]
        sort_keys      = [{ name = join("", [for _ in range(256) : "x"]) }]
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
