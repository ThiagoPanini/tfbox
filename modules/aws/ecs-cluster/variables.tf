variable "name" {
  description = "Cluster name, with up to 255 letters, digits, hyphens and underscores."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z_-]*$", var.name))
    error_message = "name must have only letters, digits, hyphens and underscores."
  }

  validation {
    condition     = length(var.name) >= 1 && length(var.name) <= 255
    error_message = "name must have from 1 to 255 characters."
  }
}

variable "container_insights" {
  description = "Container Insights mode: `disabled`, `enabled`, or `enhanced` for enhanced observability. AWS charges for the metrics it collects."
  type        = string
  default     = "disabled"
  nullable    = false

  validation {
    condition     = contains(["disabled", "enabled", "enhanced"], var.container_insights)
    error_message = "container_insights must be \"disabled\", \"enabled\" or \"enhanced\"."
  }
}

variable "capacity_providers" {
  description = <<-EOT
    Names of the capacity providers associated with the cluster: `FARGATE`, `FARGATE_SPOT` or any other that already exists in the account.

    The given list replaces the whole default. Change `default_capacity_provider_strategy` along with it, because the strategy only accepts providers from this list. To associate none, set both to `[]`.
  EOT
  type        = list(string)
  default     = ["FARGATE", "FARGATE_SPOT"]
  nullable    = false
}

variable "default_capacity_provider_strategy" {
  description = <<-EOT
    Where a service runs when it has neither a launch type nor a strategy of its own. The tasks are split between the items, and each provider appears only once.

    - `capacity_provider`: name of a provider from `capacity_providers`. ECS does not accept Fargate and EC2 providers in the same strategy.
    - `base`: minimum number of tasks that run on this provider, from 0 to 100000. Only one item may have a base above 0. Defaults to 0.
    - `weight`: share of the remaining tasks that run on this provider, relative to the other items, from 0 to 1000. Defaults to 1. With more than one item, a provider of weight 0 gets no tasks, and ECS refuses to create the service if every weight is 0.
  EOT
  type = list(object({
    capacity_provider = string
    base              = optional(number, 0)
    weight            = optional(number, 1)
  }))
  default  = [{ capacity_provider = "FARGATE" }]
  nullable = false

  validation {
    condition     = alltrue([for item in var.default_capacity_provider_strategy : contains(var.capacity_providers, item.capacity_provider)])
    error_message = "default_capacity_provider_strategy[*].capacity_provider must be one of capacity_providers. Associate the provider there or change the strategy, which must be [] when no provider is associated."
  }

  validation {
    condition     = length(distinct(var.default_capacity_provider_strategy[*].capacity_provider)) == length(var.default_capacity_provider_strategy)
    error_message = "default_capacity_provider_strategy[*].capacity_provider must be different in each item."
  }

  validation {
    condition     = alltrue([for item in var.default_capacity_provider_strategy : item.base >= 0 && item.base <= 100000])
    error_message = "default_capacity_provider_strategy[*].base must be between 0 and 100000."
  }

  validation {
    condition     = alltrue([for item in var.default_capacity_provider_strategy : item.weight >= 0 && item.weight <= 1000])
    error_message = "default_capacity_provider_strategy[*].weight must be between 0 and 1000."
  }

  validation {
    condition     = length([for item in var.default_capacity_provider_strategy : item if item.base > 0]) <= 1
    error_message = "default_capacity_provider_strategy[*].base must be above 0 in at most one item."
  }
}

variable "service_discovery" {
  description = <<-EOT
    Creates the list where the services of the cluster register the addresses of their tasks, a private DNS namespace of AWS Cloud Map, or null to create none. A service of the `ecs-service` module registers in it with its own `service_discovery`, and an HTTP API of the `api-gateway` module then finds the tasks without a load balancer. AWS charges US$ 0.50 a month for the private zone of the namespace. A change of `name` or `vpc_id` recreates the namespace, which AWS refuses while a service is registered in it.

    - `name`: domain name of the namespace, in lowercase, such as `shop.internal`.
    - `vpc_id`: ID of the VPC of the services, where the names of the namespace resolve.
  EOT
  type = object({
    name   = string
    vpc_id = string
  })
  default = null

  validation {
    condition = var.service_discovery == null ? true : try(
      length(var.service_discovery.name) <= 253 &&
      can(regex("^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?([.][a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*$", var.service_discovery.name)),
      false
    )
    error_message = "service_discovery.name must be a domain name, such as \"shop.internal\": up to 253 characters, in labels of 1 to 63 lowercase letters, digits and hyphens, with a letter or digit at both ends of each one, separated by dots and without a final one."
  }
}

variable "tags" {
  description = "Tags of the cluster and of the namespace of `service_discovery`. The association of capacity providers does not take tags."
  type        = map(string)
  default     = {}
  nullable    = false
}
