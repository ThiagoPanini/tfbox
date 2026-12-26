/**
 * Creates a DynamoDB table and, optionally, its stream and its access policy.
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
 * DynamoDB always encrypts the items, by default with a key it owns, at no cost. Set
 * `encryption` to use a KMS key.
 *
 * The access policy may name the table it belongs to, through the `arn` output of this
 * module.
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

  # Always declared, even when off: without the block, the provider leaves the table on the KMS key that it had.
  server_side_encryption {
    enabled     = var.encryption != null
    kms_key_arn = var.encryption == null ? null : var.encryption.kms_key_arn
  }

  tags = var.tags

  lifecycle {
    # Without kms_key_arn, the provider keeps the key of the state and plans no change. It writes the key managed by AWS as "".
    postcondition {
      condition     = var.encryption == null ? true : var.encryption.kms_key_arn != null || try(length(self.server_side_encryption[0].kms_key_arn), 0) == 0
      error_message = "encryption = {} does not move the table from its current KMS key to the one managed by AWS. If the table is on a key of yours, apply encryption = null first, and only then encryption = {}. If it is already on the key managed by AWS, whoever applies lacks kms:DescribeKey on alias/aws/dynamodb, which is how that key is recognized."
    }
  }
}

# Not an argument of the table, which would turn a policy that names the table into a cycle.
resource "aws_dynamodb_resource_policy" "this" {
  count = var.access_policy == null ? 0 : 1

  resource_arn = aws_dynamodb_table.this.arn
  policy       = var.access_policy.file == null ? var.access_policy.json : file(var.access_policy.file)
}
