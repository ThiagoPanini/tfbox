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
    - `type`: `S` for string, `N` for number or `B` for binary. Defaults to `S`.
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
    - `type`: `S` for string, `N` for number or `B` for binary. Defaults to `S`.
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

variable "tags" {
  description = "Tags of the table."
  type        = map(string)
  default     = {}
  nullable    = false
}
