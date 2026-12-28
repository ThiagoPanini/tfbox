variable "name" {
  description = "Function name."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z_-]+$", var.name))
    error_message = "name must have only letters, digits, hyphens and underscores."
  }

  validation {
    condition     = length("${var.name}${var.schedule == null ? "" : "-trigger"}") <= 64
    error_message = "name must have at most 64 characters, counting the -trigger suffix that the module appends to name the schedule."
  }
}

variable "description" {
  description = "Function description, of up to 256 characters."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition     = length(var.description) <= 256
    error_message = "description must have at most 256 characters."
  }
}

variable "source_dir" {
  description = "Path of the directory with the code of the function, or null to deploy the zip in `package_file`. Its content goes to the root of the package, so `handler` does not have the name of the directory."
  type        = string
  default     = null

  validation {
    condition     = (var.source_dir == null) != (var.package_file == null)
    error_message = "Exactly one of source_dir and package_file must be given: the directory with the code, or a zip that is ready."
  }

  validation {
    condition     = var.source_dir == null ? true : length(fileset(var.source_dir, "**")) > 0
    error_message = "source_dir must be a directory with at least one file. A path relative to the calling module starts with path.module."
  }
}

variable "package_file" {
  description = "Path of a zip with the code of the function, ready to run, or null to package `source_dir`. The code is at the root of the zip, with its dependencies, built for the `runtime` and the `architectures` of the function. The path must be known and the file must exist during the plan, and Lambda takes up to 50 MB this way. A path relative to the calling module starts with `path.module`."
  type        = string
  default     = null

  # Refuses a missing file and a text, such as an error page saved as the zip. Any other binary passes, a
  # zip cut in the middle too, and Lambda refuses it at the apply. Reading the first bytes of a binary
  # takes filebase64(), which adds 10 seconds to the plan with a zip of 50 MB.
  validation {
    condition     = var.package_file == null ? true : try(fileexists(var.package_file), false) && try(startswith(file(var.package_file), "PK"), true)
    error_message = "package_file must be a zip that exists during the plan. If something downloads it, check that it did. A path relative to the calling module starts with path.module."
  }
}

variable "exclude_patterns" {
  description = "Glob patterns of the files to leave out of the package, relative to `source_dir`, such as `**/*.md`. It is refused with `package_file`. A list given here replaces the default one, which null stands for and only has what editors, git and Python leave behind, and `.env` files: `**/.env*`, `**/.git/**`, `**/.gitignore`, `**/.DS_Store`, `**/Thumbs.db`, `**/.idea/**`, `**/.vscode/**`, `**/__pycache__/**`, `**/*.pyc`, `**/*.pyo` and `**/.pytest_cache/**`."
  type        = list(string)
  default     = null

  validation {
    condition     = var.exclude_patterns == null ? true : var.package_file == null
    error_message = "exclude_patterns only works with source_dir, because the zip in package_file is deployed as it is. Leave the files out when you build the zip."
  }
}

variable "runtime" {
  description = "Runtime identifier, such as `python3.14` or `nodejs24.x`."
  type        = string
  nullable    = false
}

variable "handler" {
  description = "Entry point of the code, in the format of the runtime. In Python, `<file>.<function>`, such as `main.handler`."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^\\S{1,128}$", var.handler))
    error_message = "handler must have from 1 to 128 characters, without spaces."
  }
}

variable "role_arn" {
  description = "ARN of the role the function runs with. It must exist and trust `lambda.amazonaws.com`."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/.+$", var.role_arn))
    error_message = "role_arn must be the ARN of an IAM role, such as \"arn:aws:iam::123456789012:role/orders\"."
  }
}

variable "architectures" {
  description = "Instruction set of the function, as a list with one item: `x86_64` or `arm64`."
  type        = list(string)
  default     = ["x86_64"]
  nullable    = false

  validation {
    condition     = contains(["x86_64", "arm64"], join(",", var.architectures))
    error_message = "architectures must be [\"x86_64\"] or [\"arm64\"]."
  }
}

variable "timeout" {
  description = "Time the function may run, from 1 to 900 seconds (15 minutes)."
  type        = number
  default     = 60
  nullable    = false

  validation {
    condition     = var.timeout >= 1 && var.timeout <= 900
    error_message = "timeout must be between 1 and 900 (15 minutes)."
  }
}

variable "memory_size" {
  description = "Memory of the function, from 128 to 10240 MB (10 GB). CPU grows with it."
  type        = number
  default     = 128
  nullable    = false

  validation {
    condition     = var.memory_size >= 128 && var.memory_size <= 10240
    error_message = "memory_size must be between 128 and 10240 (10 GB)."
  }
}

variable "layers" {
  description = "ARNs of the layer versions the function uses, up to 5, in the order Lambda merges them."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = length(var.layers) <= 5
    error_message = "layers must have at most 5 layer versions."
  }
}

variable "environment_variables" {
  description = "Environment variables of the function. Whoever can read the configuration of the function can read them."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "log_retention_in_days" {
  description = "Time CloudWatch keeps the logs of the function, in days: 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288 or 3653. Set to 0 to keep them forever."
  type        = number
  default     = 30
  nullable    = false

  validation {
    condition = contains(
      [0, 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653],
      var.log_retention_in_days
    )
    error_message = "log_retention_in_days must be 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288 or 3653, or 0 to keep the logs forever."
  }
}

variable "schedule" {
  description = <<-EOT
    Schedule on which EventBridge invokes the function, or null to have none.

    - `expression`: `cron(...)`, in UTC, or `rate(...)`, such as `cron(0 12 * * ? *)` or `rate(5 minutes)`.
  EOT
  type = object({
    expression = string
  })
  default = null

  validation {
    condition     = var.schedule == null ? true : can(regex("^(cron|rate)\\(.+\\)$", var.schedule.expression))
    error_message = "schedule.expression must be \"cron(...)\" or \"rate(...)\"."
  }
}

variable "vpc" {
  description = <<-EOT
    Network of yours that the function runs in, to reach what only answers there, such as a private database. Null runs it outside of any.

    - `subnet_ids`: subnets of the function, at least one. Take private ones, in two or more Availability Zones.
    - `security_group_ids`: IDs of existing security groups of the function. Defaults to none. The function needs at least one, unless `security_group` is set.
    - `security_group`: security group that the module creates for this function alone, or null to create none. The function uses it along with the ones of `security_group_ids`. It has the name of the function, which no other group of the VPC may have, and no ingress rules, because nothing connects to a function.
    - `security_group.vpc_id`: ID of the VPC of the subnets.
    - `security_group.egress_rules`: where the function may connect to. Set to `{}` to let nothing out.

    A rule is identified in the state by its key. To rename a key, use `terraform state mv` first: AWS refuses a rule equal to one that the group already has. Each rule has exactly one of the last four attributes:

    - `description`: what the rule is for.
    - `ip_protocol`: `tcp`, `udp`, `icmp`, `icmpv6`, the number of another protocol, or `-1` for all of them.
    - `from_port`: first port, or the type with ICMP. Leave it out with `-1`.
    - `to_port`: last port, included, or the code with ICMP. Leave it out with `-1`.
    - `cidr_ipv4`: range of IPv4 addresses, such as `10.0.0.0/16`.
    - `cidr_ipv6`: range of IPv6 addresses, such as `fd00:1234::/32`.
    - `prefix_list_id`: ID of a prefix list, such as the one AWS keeps with the addresses of S3 in the region.
    - `referenced_security_group_id`: ID of another security group, for the resources that use it.

    Before you set it:

    - The function loses its access to the internet, even in a public subnet. To get it back, its subnets need a route to a NAT gateway. To reach only AWS services, a VPC endpoint of each one also does.
    - The role needs the AWS managed policy `AWSLambdaVPCAccessExecutionRole`, such as through `existing_policy_arns` of the `iam-role` module. Without it, the apply keeps trying for up to 10 minutes, and then fails.
    - Joining a network takes a few minutes, and the function only answers after that.
    - With `security_group`, deleting the function, taking it out of the network or moving it to another VPC waits until AWS lets go of the old group, which takes long. Terraform gives up after 45 minutes, and the next apply finishes.
    - With only `security_group_ids`, that apply does not wait. What waits is a later deletion of one of the subnets or of those groups.
    - After 14 days without a call, the first one fails, and the function gets ready again by itself. It matters for a task that runs once a month.
  EOT
  type = object({
    subnet_ids         = list(string)
    security_group_ids = optional(list(string), [])
    security_group = optional(object({
      vpc_id = string
      egress_rules = map(object({
        description                  = optional(string)
        ip_protocol                  = string
        from_port                    = optional(number)
        to_port                      = optional(number)
        cidr_ipv4                    = optional(string)
        cidr_ipv6                    = optional(string)
        prefix_list_id               = optional(string)
        referenced_security_group_id = optional(string)
      }))
    }))
  })
  default = null

  validation {
    condition     = var.vpc == null ? true : try(length(var.vpc.subnet_ids) >= 1, false)
    error_message = "vpc.subnet_ids must have at least one subnet."
  }

  validation {
    condition     = var.vpc == null ? true : length(var.vpc.security_group_ids) >= 1 || var.vpc.security_group != null
    error_message = "vpc.security_group_ids must have at least one security group, unless vpc.security_group is set."
  }

  validation {
    condition = var.vpc == null ? true : var.vpc.security_group == null ? true : try(alltrue([
      for rule in var.vpc.security_group.egress_rules :
      length(compact([rule.cidr_ipv4, rule.cidr_ipv6, rule.prefix_list_id, rule.referenced_security_group_id])) == 1
    ]), false)
    error_message = "vpc.security_group.egress_rules[*] must have exactly one of cidr_ipv4, cidr_ipv6, prefix_list_id and referenced_security_group_id."
  }
}

variable "tags" {
  description = "Tags of the function, of its log group, of its schedule and of its security group."
  type        = map(string)
  default     = {}
  nullable    = false
}
