/**
 * Creates a DynamoDB table and, optionally, its stream.
 *
 * The table is paid per request. Set `provisioned_capacity` to reserve capacity
 * instead. The module keeps the reserved capacity at the given values, so it does
 * not work with Application Auto Scaling.
 *
 * Changing the name of the table or of a key replaces the table and deletes its
 * items. The type of a key is only applied when the table is created: changing it
 * later has no effect.
 *
 * DynamoDB always encrypts the items, here with the key it owns. The module does
 * not turn on point-in-time recovery or deletion protection.
 */

resource "aws_dynamodb_table" "this" {
  name = var.name

  hash_key  = var.partition_key.name
  range_key = var.sort_key == null ? null : var.sort_key.name

  dynamic "attribute" {
    for_each = var.sort_key == null ? [var.partition_key] : [var.partition_key, var.sort_key]

    content {
      name = attribute.value.name
      type = attribute.value.type
    }
  }

  billing_mode   = var.provisioned_capacity == null ? "PAY_PER_REQUEST" : "PROVISIONED"
  read_capacity  = var.provisioned_capacity == null ? null : var.provisioned_capacity.read_units
  write_capacity = var.provisioned_capacity == null ? null : var.provisioned_capacity.write_units

  stream_enabled   = var.stream != null
  stream_view_type = var.stream == null ? null : var.stream.view_type

  tags = var.tags
}
