variable "name" {
  description = "Name of the load balancer, with up to 32 letters, digits and hyphens. It must be unique in the account and region. Changing it recreates the load balancer, with another DNS name."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z]([0-9A-Za-z-]*[0-9A-Za-z])?$", var.name))
    error_message = "name must have only letters, digits and hyphens, with a letter or digit at both ends."
  }

  validation {
    condition     = length(var.name) <= 32
    error_message = "name must have at most 32 characters."
  }

  validation {
    condition     = !startswith(var.name, "internal-")
    error_message = "name must not start with \"internal-\", which AWS reserves."
  }
}

variable "type" {
  description = "Type of the load balancer: `application`. Changing it recreates the load balancer, with another DNS name."
  type        = string
  nullable    = false

  validation {
    condition     = var.type == "application"
    error_message = "type must be \"application\"."
  }
}

variable "subnet_ids" {
  description = "IDs of the subnets of the load balancer, at least two, in different availability zones. They must cover the zones of the subnets of the services: a task in a zone that the load balancer does not have never becomes healthy."
  type        = list(string)
  nullable    = false
}

variable "internal" {
  description = "Whether the load balancer has only private addresses. Set to false, with public subnets, to open it to the internet. Changing it recreates the load balancer, with another DNS name."
  type        = bool
  default     = true
  nullable    = false
}

variable "security_group_ids" {
  description = "IDs of existing security groups for the load balancer, at least one. Together, the groups must let the clients in, on the port of the listener, and the load balancer out to the services."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = length(var.security_group_ids) >= 1
    error_message = "security_group_ids must have at least one security group. Without any, AWS would use the default group of the VPC."
  }
}

variable "http" {
  description = <<-EOT
    HTTP listener of an Application Load Balancer, which must have one.

    - `port`: port the listener takes requests on. Defaults to 80.
    - `redirect_to_https`: whether the listener sends the client to HTTPS, and nothing to the services. Defaults to true, so that plain HTTP, which anyone on the way can read, is never taken by omission. It must be set to false: the module has no HTTPS listener to send the client to.
  EOT
  type = object({
    port              = optional(number, 80)
    redirect_to_https = optional(bool, true)
  })
  default = null

  validation {
    condition     = var.type != "application" || var.http != null
    error_message = "http must be given when type is \"application\", such as { redirect_to_https = false }. Without a listener, the load balancer would take no request."
  }

  validation {
    condition     = var.http == null ? true : !var.http.redirect_to_https
    error_message = "http.redirect_to_https must be false, because the module has no HTTPS listener to send the client to."
  }
}

variable "idle_timeout" {
  description = "Time a connection stays open with no data going through, from 1 to 4000 seconds, or null for the 60 seconds of AWS. The application must keep its idle connections for longer, or a request may reach it on a connection that it has just closed."
  type        = number
  default     = null
}

variable "deletion_protection" {
  description = "Whether AWS refuses to delete the load balancer, and so to recreate it. To do either on purpose, first apply with false."
  type        = bool
  default     = true
  nullable    = false
}

variable "tags" {
  description = "Tags of the load balancer and of its listener."
  type        = map(string)
  default     = {}
  nullable    = false
}
