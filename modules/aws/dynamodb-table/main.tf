/**
 * Creates a DynamoDB table and, optionally, its global indexes, its stream, its access
 * policy and the diagnosis of its throttling.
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
 * DynamoDB fixes the type of a key of the table when it creates the table, so do not change
 * it later. The table keeps the old type, and the apply may delete an index that uses the
 * key without being able to build it again. A new type takes a new table.
 *
 * Changing the key or the projection of a global index recreates the index, and not the
 * table. The queries to the index fail until AWS reads the whole table to build it again.
 *
 * The table is paid per request. Set `provisioned_capacity` to reserve capacity
 * instead. The module keeps the reserved capacity at the given values, so it does
 * not work with Application Auto Scaling.
 *
 * A table paid per request takes every request that comes, unless `on_demand_limits` sets a
 * limit. Two other options hold the cost: `ttl` deletes the expired items, and `table_class`
 * stores a table that is rarely read at a lower price.
 *
 * DynamoDB always encrypts the items, by default with a key it owns, at no cost. Set
 * `encryption` to use a KMS key.
 *
 * The access policy may name the table it belongs to, through the `arn` output of this
 * module.
 *
 * The module does not cover local indexes, replicas in other regions, the export of the
 * changes to Kinesis or alarms.
 */

locals {
  # DynamoDB takes each key attribute once, even when the table and several indexes use it.
  key_attributes = toset(concat(
    [var.partition_key],
    var.sort_key == null ? [] : [var.sort_key],
    flatten([for index in values(var.global_secondary_indexes) : concat(index.partition_keys, index.sort_keys)]),
  ))

  # Only the read limit comes from the table. A write to an index always comes from a write to the table, which is
  # already limited, and may cost twice as much: the same limit in the index would stop the table too early.
  index_limits = {
    for name, index in var.global_secondary_indexes : name => {
      read_units  = index.on_demand_limits.read_units == null ? var.on_demand_limits.read_units : index.on_demand_limits.read_units
      write_units = index.on_demand_limits.write_units
    }
  }
}

resource "aws_dynamodb_table" "this" {
  name = var.name

  hash_key  = var.partition_key.name
  range_key = var.sort_key == null ? null : var.sort_key.name

  dynamic "attribute" {
    for_each = local.key_attributes

    content {
      name = attribute.value.name
      type = attribute.value.type
    }
  }

  billing_mode   = var.provisioned_capacity == null ? "PAY_PER_REQUEST" : "PROVISIONED"
  read_capacity  = var.provisioned_capacity == null ? null : var.provisioned_capacity.read_units
  write_capacity = var.provisioned_capacity == null ? null : var.provisioned_capacity.write_units

  table_class = var.table_class

  # Left out without a limit, and not sent as -1: AWS refuses -1 in a table that it is creating.
  dynamic "on_demand_throughput" {
    for_each = [for limits in [var.on_demand_limits] : limits if limits.read_units != null || limits.write_units != null]

    content {
      # How the provider reads a side without a limit. It does not send the 0.
      max_read_request_units  = coalesce(on_demand_throughput.value.read_units, 0)
      max_write_request_units = coalesce(on_demand_throughput.value.write_units, 0)
    }
  }

  dynamic "global_secondary_index" {
    for_each = var.global_secondary_indexes

    content {
      name               = global_secondary_index.key
      projection_type    = global_secondary_index.value.projection_type
      non_key_attributes = global_secondary_index.value.non_key_attributes
      read_capacity      = var.provisioned_capacity == null ? null : global_secondary_index.value.provisioned_capacity.read_units
      write_capacity     = var.provisioned_capacity == null ? null : global_secondary_index.value.provisioned_capacity.write_units

      dynamic "key_schema" {
        for_each = concat(
          [for key in global_secondary_index.value.partition_keys : { name = key.name, type = "HASH" }],
          [for key in global_secondary_index.value.sort_keys : { name = key.name, type = "RANGE" }],
        )

        content {
          attribute_name = key_schema.value.name
          key_type       = key_schema.value.type
        }
      }

      # As in the table.
      dynamic "on_demand_throughput" {
        for_each = [for limits in [local.index_limits[global_secondary_index.key]] : limits if limits.read_units != null || limits.write_units != null]

        content {
          max_read_request_units  = coalesce(on_demand_throughput.value.read_units, 0)
          max_write_request_units = coalesce(on_demand_throughput.value.write_units, 0)
        }
      }
    }
  }

  stream_enabled   = var.stream != null
  stream_view_type = var.stream == null ? null : var.stream.view_type

  # Always declared, even when off: without the block, the provider leaves on a TTL that was on, and AWS goes on deleting items.
  ttl {
    enabled        = var.ttl == null ? false : var.ttl.enabled
    attribute_name = var.ttl == null ? null : var.ttl.attribute_name
  }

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

    # Without any index in the code, the provider plans no change and leaves in AWS the ones that are there.
    # can() drops the deprecation mark of the indexes, which would show a warning in every plan. The message
    # has no such way out, so it does not tell their names.
    postcondition {
      condition = !can([
        for index in self.global_secondary_index : index.name
        if !contains(keys(var.global_secondary_indexes), index.name)
      ][0])
      error_message = <<-EOT
        The table "${self.name}" still has an index that is not in global_secondary_indexes, and AWS keeps charging for it. Terraform cannot delete the last index of a table. To keep the index, declare it in global_secondary_indexes. To delete it, run this command, wait for it to be gone and plan again:

          aws dynamodb update-table --region ${self.region} --table-name ${self.name} --global-secondary-index-updates '[{"Delete":{"IndexName":"<index>"}}]'

        This one tells the names of the indexes that the table has:

          aws dynamodb describe-table --region ${self.region} --table-name ${self.name} --query 'Table.GlobalSecondaryIndexes[].IndexName'
      EOT
    }
  }
}

# Not an argument of the table, which would turn a policy that names the table into a cycle.
resource "aws_dynamodb_resource_policy" "this" {
  count = var.access_policy == null ? 0 : 1

  resource_arn = aws_dynamodb_table.this.arn
  policy       = var.access_policy.file == null ? var.access_policy.json : file(var.access_policy.file)
}
