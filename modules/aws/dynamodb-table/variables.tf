variable "name" {
  description = "Table name."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z_.-]{3,255}$", var.name))
    error_message = "name must have from 3 to 255 characters, only letters, digits, hyphens, underscores and dots."
  }
}

variable "partition_key" {
  description = <<-EOT
    Partition key.

    - `name`: name of the attribute.
    - `type`: `S` for string, `N` for number or `B` for binary. Defaults to `S`. Do not change it after the table is created: the table keeps the old type, and an index that uses the key may be lost. A new type takes a new table.
  EOT
  type = object({
    name = string
    type = optional(string, "S")
  })
  nullable = false

  validation {
    condition     = length(var.partition_key.name) >= 1 && length(var.partition_key.name) <= 255
    error_message = "partition_key.name must have from 1 to 255 characters."
  }

  validation {
    condition     = contains(["S", "N", "B"], var.partition_key.type)
    error_message = "partition_key.type must be \"S\", \"N\" or \"B\"."
  }
}

variable "sort_key" {
  description = <<-EOT
    Sort key, or null when the partition key alone identifies an item.

    - `name`: name of the attribute.
    - `type`: `S` for string, `N` for number or `B` for binary. Defaults to `S`. Do not change it after the table is created: the table keeps the old type, and an index that uses the key may be lost. A new type takes a new table.
  EOT
  type = object({
    name = string
    type = optional(string, "S")
  })
  default = null

  validation {
    condition     = var.sort_key == null ? true : length(var.sort_key.name) >= 1 && length(var.sort_key.name) <= 255
    error_message = "sort_key.name must have from 1 to 255 characters."
  }

  validation {
    condition     = var.sort_key == null ? true : var.sort_key.name != var.partition_key.name
    error_message = "sort_key.name must not be the attribute of the partition key."
  }

  validation {
    condition     = var.sort_key == null ? true : contains(["S", "N", "B"], var.sort_key.type)
    error_message = "sort_key.type must be \"S\", \"N\" or \"B\"."
  }
}

variable "provisioned_capacity" {
  description = <<-EOT
    Capacity to reserve and pay for by the hour, or null to pay per request.

    - `read_units`: read capacity units, at least 1.
    - `write_units`: write capacity units, at least 1.
  EOT
  type = object({
    read_units  = number
    write_units = number
  })
  default = null

  validation {
    condition     = var.provisioned_capacity == null ? true : var.provisioned_capacity.read_units >= 1
    error_message = "provisioned_capacity.read_units must be at least 1. To pay per request, set provisioned_capacity to null."
  }

  validation {
    condition     = var.provisioned_capacity == null ? true : var.provisioned_capacity.write_units >= 1
    error_message = "provisioned_capacity.write_units must be at least 1. To pay per request, set provisioned_capacity to null."
  }
}

variable "on_demand_limits" {
  description = <<-EOT
    Limits of a table paid per request, so that a loop in the code does not become a bill. There is none by default. Refused with `provisioned_capacity`, which is a limit by itself.

    - `read_units`: read request units per second, a whole number from 1, or -1 to lift the limit. It also applies to each index without a `read_units` of its own.
    - `write_units`: write request units per second, a whole number from 1, or -1 to lift the limit. It does not apply to the indexes: a write to an index always comes from a write to the table.

    A request over the limit is refused, and the application must try it again. AWS takes the limit as a target, and not as a guarantee: a short burst may go over it.

    AWS counts each index apart from the table and from the other indexes. With `read_units = 100` and two indexes that take it, up to 300 units per second can be read.

    Lifting a limit takes two steps: apply it as -1, and only then delete the line. Without the first step, AWS keeps the limit, every plan shows the same change, and the apply may fail. The -1 only lifts a limit that exists: AWS refuses it in a table that it is creating.
  EOT
  type = object({
    read_units  = optional(number)
    write_units = optional(number)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.on_demand_limits.read_units == null ? true : var.on_demand_limits.read_units == -1 || var.on_demand_limits.read_units >= 1 && floor(var.on_demand_limits.read_units) == var.on_demand_limits.read_units
    error_message = "on_demand_limits.read_units must be a whole number from 1, or -1 to lift the limit."
  }

  validation {
    condition     = var.on_demand_limits.write_units == null ? true : var.on_demand_limits.write_units == -1 || var.on_demand_limits.write_units >= 1 && floor(var.on_demand_limits.write_units) == var.on_demand_limits.write_units
    error_message = "on_demand_limits.write_units must be a whole number from 1, or -1 to lift the limit."
  }

  validation {
    condition     = var.provisioned_capacity == null ? true : var.on_demand_limits.read_units == null && var.on_demand_limits.write_units == null
    error_message = "on_demand_limits must have neither read_units nor write_units with provisioned_capacity, because it only limits a table paid per request."
  }
}

variable "table_class" {
  description = <<-EOT
    Storage class of the table and of its indexes.

    - `STANDARD`: the default.
    - `STANDARD_INFREQUENT_ACCESS`: storage costs less, and every request costs more. It pays off when the storage costs more than half of what the requests cost, as in a table with a long history that is rarely read.

    AWS only accepts two changes of class in 30 days.
  EOT
  type        = string
  default     = "STANDARD"
  nullable    = false

  validation {
    condition     = contains(["STANDARD", "STANDARD_INFREQUENT_ACCESS"], var.table_class)
    error_message = "table_class must be \"STANDARD\" or \"STANDARD_INFREQUENT_ACCESS\"."
  }
}

variable "global_secondary_indexes" {
  description = <<-EOT
    Global indexes, by name, to query the table by other keys. AWS charges for what an index stores and for each write to it.

    - `partition_keys`: attributes of the partition key, from 1 to 4. A query must give the value of every one.
    - `sort_keys`: attributes of the sort key, up to 4. A query uses them in the given order, without skipping one. Defaults to none.
    - `projection_type`: what the index has of each item. `ALL` for the whole item, `KEYS_ONLY` for the keys of the index and of the table, or `INCLUDE` for the keys and `non_key_attributes`. Defaults to `ALL`.
    - `non_key_attributes`: attributes to project with `INCLUDE`, and only with it. All indexes together can have up to 100, and an attribute in two indexes counts twice.
    - `provisioned_capacity`: capacity to reserve for the index, with `read_units` and `write_units`, at least 1 each. Required when the table has `provisioned_capacity`, and refused when it does not.
    - `on_demand_limits`: limits of the index, with `read_units` and `write_units`, as in the `on_demand_limits` of the table. Without `read_units`, the index takes the one of the table. Without `write_units`, it has no write limit, and the one of the table already stops the writes. A write limit that is too low in an index also stops the writes to the table. Refused when the table has `provisioned_capacity`.

    Each attribute in `partition_keys` and `sort_keys` has:

    - `name`: name of the attribute. An item without it stays out of the index.
    - `type`: `S` for string, `N` for number or `B` for binary, the same in every key that uses the attribute. Defaults to `S`.

    Changing the key or the projection of an index recreates it, and the queries to it fail until it is ready. The exception is a new type alone, in a part of the key with several attributes: the index stays as it was, unless its name changes too.

    Do not change the type of an attribute that is also a key of the table. The table keeps the old type, and the apply may delete the index without being able to build it again. A new type takes a new table.

    A new index on a full table takes a while, because AWS reads the whole table to build it.

    Lifting a limit of an index takes the same two steps as in the table. When the index takes the limit from the table, apply the -1 there. Do not keep a -1 in an index, because every plan would show a change: for it to read more than the table, give it a higher limit of its own.

    Terraform cannot delete the last index of a table: taking it out of the map is an error in the plan while the index exists, because AWS would keep charging for it. Delete it with `aws dynamodb update-table --table-name <table> --global-secondary-index-updates '[{"Delete":{"IndexName":"<index>"}}]'`, wait for it to be gone and plan again.
  EOT
  type = map(object({
    partition_keys = list(object({
      name = string
      type = optional(string, "S")
    }))
    sort_keys = optional(list(object({
      name = string
      type = optional(string, "S")
    })), [])
    projection_type    = optional(string, "ALL")
    non_key_attributes = optional(set(string), [])
    provisioned_capacity = optional(object({
      read_units  = number
      write_units = number
    }))
    on_demand_limits = optional(object({
      read_units  = optional(number)
      write_units = optional(number)
    }), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for name in keys(var.global_secondary_indexes) : can(regex("^[0-9A-Za-z_.-]{3,255}$", name))])
    error_message = "global_secondary_indexes must have only names from 3 to 255 characters, with only letters, digits, hyphens, underscores and dots."
  }

  validation {
    condition = alltrue([
      for index in values(var.global_secondary_indexes) : try(length(index.partition_keys) >= 1 && length(index.partition_keys) <= 4, false)
    ])
    error_message = "global_secondary_indexes[*].partition_keys must have from 1 to 4 attributes."
  }

  validation {
    condition     = alltrue([for index in values(var.global_secondary_indexes) : length(index.sort_keys) <= 4])
    error_message = "global_secondary_indexes[*].sort_keys must have at most 4 attributes."
  }

  validation {
    condition = alltrue(flatten([
      for index in values(var.global_secondary_indexes) : [
        for key in try(concat(index.partition_keys, index.sort_keys), []) : try(length(key.name) >= 1 && length(key.name) <= 255, false)
      ]
    ]))
    error_message = "global_secondary_indexes[*].partition_keys[*].name and global_secondary_indexes[*].sort_keys[*].name must have from 1 to 255 characters."
  }

  validation {
    condition = alltrue(flatten([
      for index in values(var.global_secondary_indexes) : [
        for key in try(concat(index.partition_keys, index.sort_keys), []) : contains(["S", "N", "B"], key.type)
      ]
    ]))
    error_message = "global_secondary_indexes[*].partition_keys[*].type and global_secondary_indexes[*].sort_keys[*].type must be \"S\", \"N\" or \"B\"."
  }

  validation {
    condition = alltrue([
      for types in values({
        for key in concat(
          [var.partition_key],
          var.sort_key == null ? [] : [var.sort_key],
          flatten([for index in values(var.global_secondary_indexes) : try(concat(index.partition_keys, index.sort_keys), [])]),
        ) : key.name => key.type... if key.name != null
      }) : length(distinct(types)) == 1
    ])
    error_message = "global_secondary_indexes[*].partition_keys[*].type and global_secondary_indexes[*].sort_keys[*].type must be the same for an attribute in every index and in the key of the table, because DynamoDB has a single type for it."
  }

  validation {
    condition     = alltrue([for index in values(var.global_secondary_indexes) : contains(["ALL", "KEYS_ONLY", "INCLUDE"], index.projection_type)])
    error_message = "global_secondary_indexes[*].projection_type must be \"ALL\", \"KEYS_ONLY\" or \"INCLUDE\"."
  }

  validation {
    condition = alltrue([
      for index in values(var.global_secondary_indexes) : (index.projection_type == "INCLUDE") == (length(index.non_key_attributes) > 0)
    ])
    error_message = "global_secondary_indexes[*].non_key_attributes must have at least one attribute when projection_type is \"INCLUDE\", and none when it is not."
  }

  validation {
    condition     = length(flatten([for index in values(var.global_secondary_indexes) : tolist(index.non_key_attributes)])) <= 100
    error_message = "global_secondary_indexes[*].non_key_attributes must have at most 100 attributes in all indexes together, where an attribute in two indexes counts twice."
  }

  validation {
    condition = alltrue([
      for index in values(var.global_secondary_indexes) : (index.provisioned_capacity == null) == (var.provisioned_capacity == null)
    ])
    error_message = "global_secondary_indexes[*].provisioned_capacity must be given when the table has provisioned_capacity, and must be null when it does not."
  }

  validation {
    condition = alltrue([
      for index in values(var.global_secondary_indexes) : index.provisioned_capacity == null ? true : try(index.provisioned_capacity.read_units >= 1, false)
    ])
    error_message = "global_secondary_indexes[*].provisioned_capacity.read_units must be at least 1."
  }

  validation {
    condition = alltrue([
      for index in values(var.global_secondary_indexes) : index.provisioned_capacity == null ? true : try(index.provisioned_capacity.write_units >= 1, false)
    ])
    error_message = "global_secondary_indexes[*].provisioned_capacity.write_units must be at least 1."
  }

  validation {
    condition = alltrue([
      for units in values(var.global_secondary_indexes)[*].on_demand_limits.read_units : units == null ? true : units == -1 || units >= 1 && floor(units) == units
    ])
    error_message = "global_secondary_indexes[*].on_demand_limits.read_units must be a whole number from 1, or -1 to lift the limit."
  }

  validation {
    condition = alltrue([
      for units in values(var.global_secondary_indexes)[*].on_demand_limits.write_units : units == null ? true : units == -1 || units >= 1 && floor(units) == units
    ])
    error_message = "global_secondary_indexes[*].on_demand_limits.write_units must be a whole number from 1, or -1 to lift the limit."
  }

  validation {
    condition = var.provisioned_capacity == null ? true : alltrue([
      for index in values(var.global_secondary_indexes) : index.on_demand_limits.read_units == null && index.on_demand_limits.write_units == null
    ])
    error_message = "global_secondary_indexes[*].on_demand_limits must have neither read_units nor write_units when the table has provisioned_capacity, because it only limits a table paid per request."
  }
}

variable "stream" {
  description = <<-EOT
    Stream with the changes of the items, or null to have none.

    - `view_type`: what a record carries. `KEYS_ONLY`, `NEW_IMAGE` for the item after the change, `OLD_IMAGE` for the item before it, or `NEW_AND_OLD_IMAGES`. Changing it replaces the stream, which gets another ARN.
  EOT
  type = object({
    view_type = string
  })
  default = null

  validation {
    condition     = var.stream == null ? true : contains(["KEYS_ONLY", "NEW_IMAGE", "OLD_IMAGE", "NEW_AND_OLD_IMAGES"], var.stream.view_type)
    error_message = "stream.view_type must be \"KEYS_ONLY\", \"NEW_IMAGE\", \"OLD_IMAGE\" or \"NEW_AND_OLD_IMAGES\"."
  }
}

variable "ttl" {
  description = <<-EOT
    Expiration of the items, or null to keep them until something deletes them. AWS deletes an expired item at no cost.

    - `attribute_name`: attribute with the expiration of the item, as a number in seconds since 1970. AWS ignores any other format, without a warning. An item without the attribute never expires. If the attribute is also a key, its type must be `N`, unless `enabled` is false.
    - `enabled`: set to false to turn the expiration off. Defaults to true.

    AWS may take a few days to delete an expired item, and until then the queries still return it: filter the expired ones out when that matters. The stream gets the deletion too, with `dynamodb.amazonaws.com` as its author.

    Turning it off takes `enabled = false` with the same `attribute_name`, because AWS requires the name. Only after that apply may the variable go away. Before it, the apply fails.

    Changing the attribute takes two applies, one hour apart: the first with `enabled = false` and the current attribute, and the second with the new one.
  EOT
  type = object({
    attribute_name = string
    enabled        = optional(bool, true)
  })
  default = null

  validation {
    condition     = var.ttl == null ? true : try(length(var.ttl.attribute_name) >= 1 && length(var.ttl.attribute_name) <= 255, false)
    error_message = "ttl.attribute_name must have from 1 to 255 characters. To turn the expiration off, keep the name and set ttl.enabled to false."
  }

  validation {
    condition = var.ttl == null ? true : !var.ttl.enabled || alltrue([
      for key in concat(
        [var.partition_key],
        var.sort_key == null ? [] : [var.sort_key],
        flatten([for index in values(var.global_secondary_indexes) : try(concat(index.partition_keys, index.sort_keys), [])]),
      ) : key.type == "N" if key.name == var.ttl.attribute_name
    ])
    error_message = "ttl.attribute_name must not be a key of type \"S\" or \"B\", of the table or of an index. DynamoDB only expires an item by a number, so the type of that key must be \"N\"."
  }
}

variable "deletion_protection" {
  description = "Whether AWS refuses to delete the table. That also blocks a change of the name of the table or of its keys, because both recreate it. Deleting the table on purpose takes two steps: apply with false, and only then delete it."
  type        = bool
  default     = true
  nullable    = false
}

variable "point_in_time_recovery" {
  description = <<-EOT
    Continuous backup of the table, on by default. It restores the table, as a new one, to any second of the period it covers.

    - `enabled`: set to false to turn the backup off and not pay for it. The points it could restore are lost. Defaults to true.
    - `recovery_period_in_days`: how many days back the table can be restored, from 1 to 35. A shorter period does not cost less, because AWS charges for the size of the table. Defaults to 35.
  EOT
  type = object({
    enabled                 = optional(bool, true)
    recovery_period_in_days = optional(number, 35)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.point_in_time_recovery.recovery_period_in_days >= 1 && var.point_in_time_recovery.recovery_period_in_days <= 35 && floor(var.point_in_time_recovery.recovery_period_in_days) == var.point_in_time_recovery.recovery_period_in_days
    error_message = "point_in_time_recovery.recovery_period_in_days must be a whole number from 1 to 35."
  }
}

variable "encryption" {
  description = <<-EOT
    KMS key that encrypts the table, its indexes, its stream and its backups. Null, the default, uses the key that DynamoDB owns, at no cost. `{}` uses the key that AWS manages in your account, `alias/aws/dynamodb`. KMS charges for the use of any key but the one that DynamoDB owns. None of these turns encryption off, because AWS does not allow it.

    - `kms_key_arn`: ARN of a KMS key of yours, and not of an alias. If the key is disabled or deleted, the table can no longer be read or written.

    Whoever applies `{}` needs `kms:DescribeKey` on `alias/aws/dynamodb`. Changing a key of yours to `{}` takes two steps: apply with null, and only then with `{}`. Every other change takes a single apply.
  EOT
  type = object({
    kms_key_arn = optional(string)
  })
  default = null

  validation {
    condition     = try(var.encryption.kms_key_arn, null) == null ? true : can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.encryption.kms_key_arn))
    error_message = "encryption.kms_key_arn must be the ARN of a KMS key, such as \"arn:aws:kms:us-east-1:123456789012:key/1234abcd-12ab-34cd-56ef-1234567890ab\", and not of an alias. To use the key managed by AWS, set encryption to {}."
  }
}

variable "access_policy" {
  description = <<-EOT
    Access policy of the table, or null to leave access to IAM policies only. Set exactly one attribute.

    - `json`: policy document. It may refer to the outputs of this module, such as the table ARN.
    - `file`: path of a file with the policy document.

    Access from another account also depends on the key in `encryption`. The one that DynamoDB owns needs nothing else. A key of yours must allow that account in its own policy. With the one managed by AWS, there is no access from another account.
  EOT
  type = object({
    json = optional(string)
    file = optional(string)
  })
  default = null

  validation {
    condition     = var.access_policy == null ? true : (var.access_policy.json == null) != (var.access_policy.file == null)
    error_message = "access_policy must have either json or file. To have no access policy, set access_policy to null."
  }
}

variable "contributor_insights" {
  description = <<-EOT
    Diagnosis of the throttling, with CloudWatch Contributor Insights: it shows which keys of the table, and of each global index, have the most refused requests. Null, the default, leaves it off, because it has a fixed charge. `{}` turns it on.

    - `mode`: `THROTTLED_KEYS` shows the keys with the most throttled requests. `ACCESSED_AND_THROTTLED_KEYS` also shows the keys with the most reads and writes. Changing it deletes the rules and creates them again, so the history starts over. Defaults to `THROTTLED_KEYS`.

    Recreating the table also starts over its history and the one of every index. Recreating an index starts over only its own.

    CloudWatch charges a fixed price per month for each rule, and also for the requests that the rules count. With `THROTTLED_KEYS`, the table and each index create one rule each, or two when they have a sort key. With `ACCESSED_AND_THROTTLED_KEYS`, they create two rules each, or four when they have a sort key.

    Neither mode shows a write that is throttled because an index lacks write capacity: AWS does not measure it.

    CloudWatch shows the values of the keys in plain text, and does not encrypt them with the key in `encryption`.

    AWS creates the service-linked role `AWSServiceRoleForDynamoDBCloudWatchContributorInsights` the first time that an account uses this. Whoever applies needs `iam:CreateServiceLinkedRole`, unless the role already exists. With a KMS key of yours in `encryption`, they also need `kms:Decrypt` on it.
  EOT
  type = object({
    mode = optional(string, "THROTTLED_KEYS")
  })
  default = null

  validation {
    condition     = var.contributor_insights == null ? true : contains(["THROTTLED_KEYS", "ACCESSED_AND_THROTTLED_KEYS"], var.contributor_insights.mode)
    error_message = "contributor_insights.mode must be \"THROTTLED_KEYS\" or \"ACCESSED_AND_THROTTLED_KEYS\"."
  }
}

variable "tags" {
  description = "Tags of the table."
  type        = map(string)
  default     = {}
  nullable    = false
}
