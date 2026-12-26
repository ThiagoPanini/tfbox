variable "name" {
  description = "Queue name, without the .fifo suffix, which the module appends to FIFO queues."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z_-]+$", var.name))
    error_message = "name must have only letters, digits, hyphens and underscores. Leave out the .fifo suffix: the module appends it."
  }

  validation {
    condition     = length("${var.name}${var.dead_letter_queue == null ? "" : "-dlq"}${local.fifo_suffix}") <= 80
    error_message = "name must have at most 80 characters, counting the -dlq and .fifo suffixes that the module appends."
  }
}

variable "fifo" {
  description = <<-EOT
    FIFO options, or null to create a standard queue.

    - `content_based_deduplication`: whether SQS derives the deduplication ID from the message body.
    - `deduplication_scope`: `messageGroup` or `queue`.
    - `throughput_limit`: `perQueue`, or `perMessageGroupId` for high throughput, which requires the `messageGroup` scope.
  EOT
  type = object({
    content_based_deduplication = optional(bool, false)
    deduplication_scope         = optional(string, "messageGroup")
    throughput_limit            = optional(string, "perQueue")
  })
  default = null

  validation {
    condition     = try(contains(["messageGroup", "queue"], var.fifo.deduplication_scope), true)
    error_message = "fifo.deduplication_scope must be \"messageGroup\" or \"queue\"."
  }

  validation {
    condition = try(
      var.fifo.throughput_limit == "perQueue" ||
      (var.fifo.throughput_limit == "perMessageGroupId" && var.fifo.deduplication_scope == "messageGroup"),
      true
    )
    error_message = "fifo.throughput_limit must be \"perQueue\" or, with the \"messageGroup\" deduplication scope, \"perMessageGroupId\"."
  }
}

variable "visibility_timeout_seconds" {
  description = "Time a received message stays hidden from other consumers, from 0 to 43200 seconds (12 hours)."
  type        = number
  default     = 30
  nullable    = false

  validation {
    condition     = var.visibility_timeout_seconds >= 0 && var.visibility_timeout_seconds <= 43200
    error_message = "visibility_timeout_seconds must be between 0 and 43200 (12 hours)."
  }
}

variable "message_retention_seconds" {
  description = "Time SQS keeps a message that is not deleted, from 60 to 1209600 seconds (14 days)."
  type        = number
  default     = 345600
  nullable    = false

  validation {
    condition     = var.message_retention_seconds >= 60 && var.message_retention_seconds <= 1209600
    error_message = "message_retention_seconds must be between 60 and 1209600 (14 days)."
  }
}

variable "delay_seconds" {
  description = "Time a new message stays hidden from every consumer, from 0 to 900 seconds (15 minutes)."
  type        = number
  default     = 0
  nullable    = false

  validation {
    condition     = var.delay_seconds >= 0 && var.delay_seconds <= 900
    error_message = "delay_seconds must be between 0 and 900 (15 minutes)."
  }
}

variable "max_message_size" {
  description = "Largest message accepted, from 1024 to 1048576 bytes (1 MiB)."
  type        = number
  default     = 262144
  nullable    = false

  validation {
    condition     = var.max_message_size >= 1024 && var.max_message_size <= 1048576
    error_message = "max_message_size must be between 1024 and 1048576 (1 MiB)."
  }
}

variable "receive_wait_time_seconds" {
  description = "Time a receive call waits for a message to arrive, from 0 to 20 seconds. Long polling is on when it is not 0."
  type        = number
  default     = 0
  nullable    = false

  validation {
    condition     = var.receive_wait_time_seconds >= 0 && var.receive_wait_time_seconds <= 20
    error_message = "receive_wait_time_seconds must be between 0 and 20."
  }
}

variable "encryption" {
  description = <<-EOT
    Encryption at rest, with the key managed by SQS by default. It also applies to the dead-letter queue.

    - `enabled`: set to false to store the messages unencrypted.
    - `kms_key_id`: ID, ARN or alias of the KMS key that replaces the one managed by SQS.
    - `kms_data_key_reuse_period_seconds`: time SQS reuses a data key before calling KMS again, from 60 to 86400 seconds (24 hours). Only used with `kms_key_id`.
  EOT
  type = object({
    enabled                           = optional(bool, true)
    kms_key_id                        = optional(string)
    kms_data_key_reuse_period_seconds = optional(number, 300)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.encryption.enabled || var.encryption.kms_key_id == null
    error_message = "encryption.kms_key_id turns encryption on. Remove it, or leave encryption.enabled out."
  }

  validation {
    condition     = var.encryption.kms_data_key_reuse_period_seconds >= 60 && var.encryption.kms_data_key_reuse_period_seconds <= 86400
    error_message = "encryption.kms_data_key_reuse_period_seconds must be between 60 and 86400 (24 hours)."
  }
}

variable "access_policy" {
  description = <<-EOT
    Access policy of the queue, or null to leave access to IAM policies only. Set exactly one attribute.

    - `json`: policy document. It may refer to the outputs of this module, such as the queue ARN.
    - `file`: path of a file with the policy document.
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

variable "dead_letter_queue" {
  description = <<-EOT
    Dead-letter queue settings, or null to create none. An omitted attribute takes the value of the main queue.

    - `max_receive_count`: times a message is received before it is moved, from 1 to 1000. Defaults to 5.
    - The others have the meaning and the limits of the variables of the same name. `fifo` replaces all the FIFO options at once and is only accepted when the main queue is FIFO.
  EOT
  type = object({
    max_receive_count          = optional(number, 5)
    visibility_timeout_seconds = optional(number)
    message_retention_seconds  = optional(number)
    delay_seconds              = optional(number)
    max_message_size           = optional(number)
    receive_wait_time_seconds  = optional(number)
    fifo = optional(object({
      content_based_deduplication = optional(bool, false)
      deduplication_scope         = optional(string, "messageGroup")
      throughput_limit            = optional(string, "perQueue")
    }))
  })
  default = null

  # Comparing null is an error, which try turns into true: an omitted attribute is valid.
  validation {
    condition     = try(var.dead_letter_queue.max_receive_count >= 1 && var.dead_letter_queue.max_receive_count <= 1000, true)
    error_message = "dead_letter_queue.max_receive_count must be between 1 and 1000."
  }

  validation {
    condition     = try(var.dead_letter_queue.visibility_timeout_seconds >= 0 && var.dead_letter_queue.visibility_timeout_seconds <= 43200, true)
    error_message = "dead_letter_queue.visibility_timeout_seconds must be between 0 and 43200 (12 hours)."
  }

  validation {
    condition     = try(var.dead_letter_queue.message_retention_seconds >= 60 && var.dead_letter_queue.message_retention_seconds <= 1209600, true)
    error_message = "dead_letter_queue.message_retention_seconds must be between 60 and 1209600 (14 days)."
  }

  validation {
    condition     = try(var.dead_letter_queue.delay_seconds >= 0 && var.dead_letter_queue.delay_seconds <= 900, true)
    error_message = "dead_letter_queue.delay_seconds must be between 0 and 900 (15 minutes)."
  }

  validation {
    condition     = try(var.dead_letter_queue.max_message_size >= 1024 && var.dead_letter_queue.max_message_size <= 1048576, true)
    error_message = "dead_letter_queue.max_message_size must be between 1024 and 1048576 (1 MiB)."
  }

  validation {
    condition     = try(var.dead_letter_queue.receive_wait_time_seconds >= 0 && var.dead_letter_queue.receive_wait_time_seconds <= 20, true)
    error_message = "dead_letter_queue.receive_wait_time_seconds must be between 0 and 20."
  }

  validation {
    condition     = try(var.dead_letter_queue.fifo == null, true) || var.fifo != null
    error_message = "dead_letter_queue.fifo requires fifo, because a dead-letter queue has the type of its main queue."
  }

  validation {
    condition     = try(contains(["messageGroup", "queue"], var.dead_letter_queue.fifo.deduplication_scope), true)
    error_message = "dead_letter_queue.fifo.deduplication_scope must be \"messageGroup\" or \"queue\"."
  }

  validation {
    condition = try(
      var.dead_letter_queue.fifo.throughput_limit == "perQueue" ||
      (var.dead_letter_queue.fifo.throughput_limit == "perMessageGroupId" && var.dead_letter_queue.fifo.deduplication_scope == "messageGroup"),
      true
    )
    error_message = "dead_letter_queue.fifo.throughput_limit must be \"perQueue\" or, with the \"messageGroup\" deduplication scope, \"perMessageGroupId\"."
  }
}

variable "tags" {
  description = "Tags of both queues."
  type        = map(string)
  default     = {}
  nullable    = false
}
