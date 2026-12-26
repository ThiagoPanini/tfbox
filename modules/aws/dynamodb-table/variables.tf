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

variable "tags" {
  description = "Tags of the table."
  type        = map(string)
  default     = {}
  nullable    = false
}
