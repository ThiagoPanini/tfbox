# The provider plans a new mode as an update, which it does not know how to do: the apply fails. So a new
# mode replaces the diagnosis of the table and of every index.
resource "terraform_data" "insights_mode" {
  count = var.contributor_insights == null ? 0 : 1

  input = var.contributor_insights.mode
}

# What makes AWS build an index again, which also deletes its rules.
resource "terraform_data" "insights_index" {
  for_each = var.contributor_insights == null ? {} : var.global_secondary_indexes

  input = {
    partition_keys     = each.value.partition_keys
    sort_keys          = each.value.sort_keys
    projection_type    = each.value.projection_type
    non_key_attributes = each.value.non_key_attributes
  }
}

# Only names tie these resources to the table and to its indexes. Without the triggers, a table or an index
# that is recreated with the same name would be left without a diagnosis.
resource "aws_dynamodb_contributor_insights" "table" {
  count = var.contributor_insights == null ? 0 : 1

  table_name = aws_dynamodb_table.this.name
  mode       = var.contributor_insights.mode

  lifecycle {
    replace_triggered_by = [
      aws_dynamodb_table.this.id,
      terraform_data.insights_mode,
    ]
  }
}

resource "aws_dynamodb_contributor_insights" "index" {
  for_each = var.contributor_insights == null ? {} : var.global_secondary_indexes

  table_name = aws_dynamodb_table.this.name
  index_name = each.key
  mode       = var.contributor_insights.mode

  lifecycle {
    replace_triggered_by = [
      aws_dynamodb_table.this.id,
      terraform_data.insights_mode,
      terraform_data.insights_index[each.key],
    ]
  }
}
