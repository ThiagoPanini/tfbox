/**
 * Creates a DynamoDB table and, optionally, its stream.
 *
 * The table is protected by default. AWS refuses to delete it, and a continuous backup
 * restores it, as a new table, to any second of the last 35 days. AWS charges for the
 * backup by the size of the table. Each protection is turned off on its own, with
 * `deletion_protection` and `point_in_time_recovery`.
 *
 * Changing the name of the table or of a key, or adding or removing the sort key,
 * recreates the table without its items. With the deletion protection on, AWS refuses
 * that too. To do it on purpose, or to delete the table, takes two steps: apply with
 * `deletion_protection = false`, and only then make the change or run the destroy.
 *
 * The type of a key is only applied when the table is created: changing it later has no
 * effect.
 *
 * The table is paid per request. Set `provisioned_capacity` to reserve capacity
 * instead. The module keeps the reserved capacity at the given values, so it does
 * not work with Application Auto Scaling.
 *
 * DynamoDB always encrypts the items, here with the key it owns.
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

  deletion_protection_enabled = var.deletion_protection

  # Always declared, even when off: without the block, the provider leaves on a backup that was on.
  point_in_time_recovery {
    enabled                 = var.point_in_time_recovery.enabled
    recovery_period_in_days = var.point_in_time_recovery.recovery_period_in_days
  }

  tags = var.tags
}
