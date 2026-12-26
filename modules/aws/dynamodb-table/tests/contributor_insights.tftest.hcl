mock_provider "aws" {}

variables {
  name          = "orders"
  partition_key = { name = "customer_id" }
}

# The simulated provider plans every run from nothing, so it never replaces a resource. That a new mode, or a
# table or an index that is recreated, replaces the diagnosis is proven in plans.py.
run "diagnoses_nothing_by_default" {
  command = plan

  variables {
    global_secondary_indexes = {
      by_email = { partition_keys = [{ name = "email" }] }
    }
  }

  assert {
    condition     = length(aws_dynamodb_contributor_insights.table) == 0 && length(aws_dynamodb_contributor_insights.index) == 0
    error_message = "The diagnosis has a fixed charge, so it must only exist on request."
  }
}

run "diagnoses_the_throttling_of_a_table_without_indexes" {
  command = plan

  variables {
    contributor_insights = {}
  }

  assert {
    condition = (
      one(aws_dynamodb_contributor_insights.table).table_name == "orders" &&
      one(aws_dynamodb_contributor_insights.table).index_name == null
    )
    error_message = "The diagnosis must be of the table itself."
  }

  assert {
    condition     = one(aws_dynamodb_contributor_insights.table).mode == "THROTTLED_KEYS"
    error_message = "By default, only the throttled keys must be shown, because the other mode doubles the rules."
  }
}

run "diagnoses_the_throttling_of_each_index_too" {
  command = plan

  variables {
    contributor_insights = {}
    global_secondary_indexes = {
      by_email  = { partition_keys = [{ name = "email" }] }
      by_status = { partition_keys = [{ name = "status" }] }
    }
  }

  assert {
    condition     = length(aws_dynamodb_contributor_insights.table) == 1
    error_message = "The table must keep its own diagnosis."
  }

  # Under the name of the index, so that another index does not move it.
  assert {
    condition = {
      for key, insights in aws_dynamodb_contributor_insights.index : key => [insights.table_name, insights.index_name, insights.mode]
      } == {
      by_email  = ["orders", "by_email", "THROTTLED_KEYS"]
      by_status = ["orders", "by_status", "THROTTLED_KEYS"]
    }
    error_message = "Every index must have a diagnosis, because the throttling of an index holds back the table."
  }
}

# Left out of the real apply because of the cost: this mode doubles the rules, and each one has a fixed charge.
run "shows_the_most_accessed_keys_on_request" {
  command = plan

  variables {
    contributor_insights = { mode = "ACCESSED_AND_THROTTLED_KEYS" }
    global_secondary_indexes = {
      by_email = { partition_keys = [{ name = "email" }] }
    }
  }

  assert {
    condition = (
      one(aws_dynamodb_contributor_insights.table).mode == "ACCESSED_AND_THROTTLED_KEYS" &&
      aws_dynamodb_contributor_insights.index["by_email"].mode == "ACCESSED_AND_THROTTLED_KEYS"
    )
    error_message = "The table and the index must both show the most accessed keys too."
  }
}

run "rejects_an_unknown_insights_mode" {
  command = plan

  variables {
    contributor_insights = { mode = "ACCESSED_KEYS" }
  }

  expect_failures = [var.contributor_insights]
}
