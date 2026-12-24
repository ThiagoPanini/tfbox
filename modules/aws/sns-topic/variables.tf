variable "name" {
  description = "Topic name, without the .fifo suffix, which the module appends to FIFO topics."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z_-]+$", var.name))
    error_message = "name must have only letters, digits, hyphens and underscores. Leave out the .fifo suffix: the module appends it."
  }

  validation {
    condition     = length("${var.name}${local.fifo_suffix}") <= 256
    error_message = "name must have at most 256 characters, counting the .fifo suffix that the module appends."
  }
}

variable "display_name" {
  description = "Sender name of the email notifications, with up to 100 characters."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition     = length(var.display_name) <= 100
    error_message = "display_name must have at most 100 characters."
  }
}

variable "fifo" {
  description = <<-EOT
    FIFO options, or null to create a standard topic.

    - `content_based_deduplication`: whether SNS derives the deduplication ID from the message body.
  EOT
  type = object({
    content_based_deduplication = optional(bool, false)
  })
  default = null
}

variable "encryption" {
  description = <<-EOT
    Encryption at rest, with the AWS managed key of SNS (`alias/aws/sns`) by default.

    - `enabled`: set to false to store the messages unencrypted.
    - `kms_key_id`: ID, ARN or alias of the KMS key that replaces the AWS managed one.
  EOT
  type = object({
    enabled    = optional(bool, true)
    kms_key_id = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.encryption.enabled || var.encryption.kms_key_id == null
    error_message = "encryption.kms_key_id turns encryption on. Remove it, or leave encryption.enabled out."
  }
}

variable "access_policy" {
  description = <<-EOT
    Access policy of the topic, or null for the one SNS creates, which only serves the account that owns the topic. Set exactly one attribute.

    - `json`: policy document. It may refer to the outputs of this module, such as the topic ARN.
    - `file`: path of a file with the policy document.
  EOT
  type = object({
    json = optional(string)
    file = optional(string)
  })
  default = null

  validation {
    condition     = var.access_policy == null ? true : (var.access_policy.json == null) != (var.access_policy.file == null)
    error_message = "access_policy must have either json or file. To keep the policy SNS creates, set access_policy to null."
  }
}

variable "subscriptions" {
  description = <<-EOT
    Subscriptions of the topic, by a key that identifies each one in the state. To rename a key, use `terraform state mv` first: SNS takes the old and the new subscription as the same one, and the apply may delete it.

    - `protocol`: `sqs`, `lambda`, `http`, `https` or `email`. A FIFO topic only accepts `sqs`.
    - `endpoint`: ARN of the queue or of the function, URL or email address.
    - `endpoint_auto_confirms`: whether an `http` or `https` endpoint confirms the subscription by itself. When true, the apply waits for the confirmation. Defaults to false.
    - `raw_message_delivery`: whether an `sqs`, `http` or `https` endpoint receives the message as it was published, without the SNS metadata around it. Defaults to false.
  EOT
  type = map(object({
    protocol               = string
    endpoint               = string
    endpoint_auto_confirms = optional(bool, false)
    raw_message_delivery   = optional(bool, false)
  }))
  default  = {}
  nullable = false

  validation {
    condition = alltrue([
      for subscription in var.subscriptions : contains(["sqs", "lambda", "http", "https", "email"], subscription.protocol)
    ])
    error_message = "subscriptions[*].protocol must be \"sqs\", \"lambda\", \"http\", \"https\" or \"email\"."
  }

  validation {
    condition = alltrue([
      for subscription in var.subscriptions : contains(["sqs", "http", "https"], subscription.protocol) if subscription.raw_message_delivery
    ])
    error_message = "subscriptions[*].raw_message_delivery requires the \"sqs\", \"http\" or \"https\" protocol."
  }

  validation {
    condition     = var.fifo == null || alltrue([for subscription in var.subscriptions : subscription.protocol == "sqs"])
    error_message = "subscriptions[*].protocol must be \"sqs\" in a FIFO topic, which only delivers to SQS queues."
  }
}

variable "data_protection_policy" {
  description = <<-EOT
    Data protection policy of the topic, or null to have none. It requires a standard topic. Set exactly one attribute.

    - `json`: policy document.
    - `file`: path of a file with the policy document.
  EOT
  type = object({
    json = optional(string)
    file = optional(string)
  })
  default = null

  validation {
    condition     = var.data_protection_policy == null ? true : (var.data_protection_policy.json == null) != (var.data_protection_policy.file == null)
    error_message = "data_protection_policy must have either json or file. To have no data protection policy, set data_protection_policy to null."
  }

  validation {
    condition     = var.data_protection_policy == null || var.fifo == null
    error_message = "data_protection_policy requires a standard topic. Remove it, or leave fifo out."
  }
}

variable "tags" {
  description = "Tags of the topic."
  type        = map(string)
  default     = {}
  nullable    = false
}
