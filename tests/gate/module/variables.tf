variable "name" {
  description = "Queue name."
  type        = string

  validation {
    condition     = length(var.name) <= 76
    error_message = "The name must have at most 76 characters, so that the derived names fit the limit of 80."
  }
}

variable "dead_letter_queue" {
  description = "Dead-letter queue settings, or null to create none."
  type = object({
    message_retention_seconds = optional(number, 1209600)
  })
  default = null

  validation {
    condition     = var.dead_letter_queue == null ? true : var.dead_letter_queue.message_retention_seconds >= 60
    error_message = "message_retention_seconds must be at least 60."
  }
}

variable "tags" {
  description = "Tags applied to every resource."
  type        = map(string)
  default     = {}
}

variable "region" {
  description = "Region of the queue, or null for the one of the provider."
  type        = string
  default     = null
}
