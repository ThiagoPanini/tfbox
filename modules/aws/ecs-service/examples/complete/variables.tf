variable "name_prefix" {
  description = "Prefix of every resource name."
  type        = string
}

variable "permissions_boundary_arn" {
  description = "ARN of the permissions boundary of the roles, or null to have none."
  type        = string
  default     = null
}
