variable "name" {
  description = <<-EOT
    Name of the service, with up to 255 letters, digits, hyphens and underscores. With `build`, letters must be lowercase. With `load_balancer.rule` or `load_balancer.listener`, it has up to 27 characters and no underscore. With `service_discovery`, it has up to 63 characters, no underscore, and a letter or digit at both ends.

    It must be unique in the account and region, because it also names what the module creates: the task definition family, the container, the image repository, the security group and the Cloud Map service have this name, the log group is `/ecs/<name>`, and the target group, the scaling policies and the alarms start with `<name>-`.
  EOT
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

  validation {
    condition     = var.build == null ? true : length(var.name) >= 2 && can(regex("^[a-z0-9]+((_|__|-+)[a-z0-9]+)*$", var.name))
    error_message = "name must also be the name of an ECR repository when build is given: 2 or more lowercase letters, digits, hyphens and underscores, with a letter or digit at both ends and at most two underscores in a row."
  }

  validation {
    condition     = var.load_balancer == null ? true : var.load_balancer.rule == null && var.load_balancer.listener == null ? true : length(var.name) <= 27 && can(regex("^[0-9A-Za-z]([0-9A-Za-z-]*[0-9A-Za-z])?$", var.name))
    error_message = "name must also fit in the name of a target group with load_balancer.rule or load_balancer.listener: up to 27 letters, digits and hyphens, with a letter or digit at both ends and no underscore."
  }
}

variable "cluster_arn" {
  description = "ARN of the cluster the service runs in. The capacity providers of `capacity_provider_strategy` must already be associated with it."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:ecs:[a-z0-9-]+:[0-9]{12}:cluster/.+$", var.cluster_arn))
    error_message = "cluster_arn must be the ARN of an ECS cluster, such as \"arn:aws:ecs:us-east-1:123456789012:cluster/main\"."
  }
}

variable "subnet_ids" {
  description = "IDs of the subnets the tasks run in. ECS spreads the tasks between their availability zones."
  type        = list(string)
  nullable    = false

  validation {
    condition     = length(var.subnet_ids) >= 1
    error_message = "subnet_ids must have at least one subnet."
  }
}

variable "execution_role_arn" {
  description = "ARN of the role ECS uses to pull the image, to read `secrets` and to write the logs. It must trust `ecs-tasks.amazonaws.com`."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/.+$", var.execution_role_arn))
    error_message = "execution_role_arn must be the ARN of an IAM role, such as \"arn:aws:iam::123456789012:role/orders-execution\"."
  }
}

variable "task_role_arn" {
  description = "ARN of the role the code of the container runs with, or null to give it no AWS credentials. It must trust `ecs-tasks.amazonaws.com`."
  type        = string
  default     = null

  validation {
    condition     = var.task_role_arn == null ? true : can(regex("^arn:aws[a-z-]*:iam::[0-9]{12}:role/.+$", var.task_role_arn))
    error_message = "task_role_arn must be the ARN of an IAM role, such as \"arn:aws:iam::123456789012:role/orders-task\", or null."
  }
}

variable "image" {
  description = "Reference of the image the container runs, such as `123456789012.dkr.ecr.us-east-1.amazonaws.com/orders:1.4.0`, or null to build one with `build`. Only a new reference is a change: an image sent again under the same tag is not deployed."
  type        = string
  default     = null

  validation {
    condition     = (var.image == null) != (var.build == null)
    error_message = "Exactly one of image and build must be given: the reference of a ready image, or the directory to build one from."
  }

  validation {
    condition     = var.image != ""
    error_message = "image must be the reference of an image, such as \"123456789012.dkr.ecr.us-east-1.amazonaws.com/orders:1.4.0\", or null."
  }
}

variable "build" {
  description = <<-EOT
    Builds the image from a directory with a Dockerfile, on the machine that runs `terraform apply`, and sends it to an ECR repository that the module creates with the name of the service. Null runs the one in `image`.

    - `source_dir`: path of the directory with the code, which is also the context of the build. A path relative to the calling module starts with `path.module`.
    - `dockerfile`: path of the Dockerfile, relative to `source_dir`. Defaults to `Dockerfile`.
    - `exclude_patterns`: glob patterns of the files that may change without a new image, relative to `source_dir`, such as `**/*.md`. They still go into the image: what stays out of it is up to the `.dockerignore` file of the directory. A list given here replaces the default one, which only has what editors, git and Python leave behind, and `.env` files.
    - `args`: values of the `ARG` instructions of the Dockerfile. They are visible in the plan and may stay in the image, so none can be a secret.
    - `keep_images`: number of images to keep in the repository, counted from the last one sent. An older one is deleted, and a deployment can no longer go back to it. Defaults to 10. Set to 0 to keep all of them.
    - `kms_key_arn`: ARN of an existing KMS key that encrypts the images, or null to use the encryption of ECR. A repository never changes its key, so a change here recreates it. ECR refuses a second repository of the same name: delete the current one yourself, with its images, right before the apply that changes the key, which builds and sends the image again.
  EOT
  type = object({
    source_dir = string
    dockerfile = optional(string, "Dockerfile")
    exclude_patterns = optional(list(string), [
      "**/.env*",
      "**/.git",
      "**/.git/**",
      "**/.gitignore",
      "**/.DS_Store",
      "**/Thumbs.db",
      "**/.idea/**",
      "**/.vscode/**",
      "**/__pycache__/**",
      "**/*.pyc",
      "**/*.pyo",
      "**/.pytest_cache/**",
    ])
    args        = optional(map(string), {})
    keep_images = optional(number, 10)
    kms_key_arn = optional(string)
  })
  default = null

  validation {
    condition     = var.build == null ? true : length(fileset(var.build.source_dir, var.build.dockerfile)) == 1
    error_message = "build.source_dir must be a directory that has the file of build.dockerfile, \"Dockerfile\" by default. A path relative to the calling module starts with path.module."
  }

  validation {
    condition     = var.build == null ? true : alltrue([for value in values(var.build.args) : value != null])
    error_message = "build.args[*] must have a value, which may be an empty string."
  }

  validation {
    condition     = var.build == null ? true : var.build.keep_images >= 0 && floor(var.build.keep_images) == var.build.keep_images
    error_message = "build.keep_images must be a whole number of 1 or more, or 0 to keep every image."
  }

  validation {
    condition     = try(var.build.kms_key_arn, null) == null ? true : can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.build.kms_key_arn))
    error_message = "build.kms_key_arn must be the ARN of a KMS key, such as \"arn:aws:kms:us-east-1:123456789012:key/1234abcd-12ab-34cd-56ef-1234567890ab\", and not of an alias, or null."
  }
}

variable "cpu" {
  description = "CPU units of the task, where 1024 is one vCPU: 256, 512, 1024, 2048, 4096, 8192, 16384 or 32768."
  type        = number
  default     = 256
  nullable    = false

  validation {
    condition     = contains([256, 512, 1024, 2048, 4096, 8192, 16384, 32768], var.cpu)
    error_message = "cpu must be 256, 512, 1024, 2048, 4096, 8192, 16384 or 32768."
  }
}

variable "memory" {
  description = <<-EOT
    Memory of the task, in MiB. What Fargate accepts depends on `cpu`:

    - `256`: 512, 1024 or 2048.
    - `512`: from 1024 to 4096, in steps of 1024.
    - `1024`: from 2048 to 8192, in steps of 1024.
    - `2048`: from 4096 to 16384, in steps of 1024.
    - `4096`: from 8192 to 30720, in steps of 1024.
    - `8192`: from 16384 to 61440, in steps of 4096.
    - `16384`: from 32768 to 122880, in steps of 8192.
    - `32768`: 61440, 122880 or 249856.
  EOT
  type        = number
  default     = 512
  nullable    = false

  validation {
    # A cpu that is not in the table fails in its own validation.
    condition = try(contains({
      256   = [512, 1024, 2048]
      512   = range(1024, 4097, 1024)
      1024  = range(2048, 8193, 1024)
      2048  = range(4096, 16385, 1024)
      4096  = range(8192, 30721, 1024)
      8192  = range(16384, 61441, 4096)
      16384 = range(32768, 122881, 8192)
      32768 = [61440, 122880, 249856]
    }[var.cpu], var.memory), true)
    error_message = "memory must be one that Fargate accepts for the cpu: 512, 1024 or 2048 with 256; 1024 to 4096 with 512; 2048 to 8192 with 1024; 4096 to 16384 with 2048; 8192 to 30720 with 4096, all in steps of 1024; 16384 to 61440 with 8192, in steps of 4096; 32768 to 122880 with 16384, in steps of 8192; 61440, 122880 or 249856 with 32768."
  }
}

variable "cpu_architecture" {
  description = "Architecture of the tasks: `X86_64` or `ARM64`. A ready image must support it, and `build` builds the image for it."
  type        = string
  default     = "X86_64"
  nullable    = false

  validation {
    condition     = contains(["X86_64", "ARM64"], var.cpu_architecture)
    error_message = "cpu_architecture must be \"X86_64\" or \"ARM64\"."
  }
}

variable "desired_count" {
  description = "Number of tasks the service keeps running. Set to 0 to run none. It is not used with `autoscaling`."
  type        = number
  default     = 1
  nullable    = false

  validation {
    condition     = var.desired_count >= 0 && floor(var.desired_count) == var.desired_count
    error_message = "desired_count must be a whole number, of 0 or more."
  }
}

variable "capacity_provider_strategy" {
  description = <<-EOT
    Where the tasks run. They are split between the items, and each provider appears only once. The default strategy of the cluster is not used.

    - `capacity_provider`: `FARGATE`, or `FARGATE_SPOT`, which costs less and may stop a task with a two-minute warning.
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
    condition     = length(var.capacity_provider_strategy) >= 1
    error_message = "capacity_provider_strategy must have at least one item."
  }

  validation {
    condition     = alltrue([for item in var.capacity_provider_strategy : contains(["FARGATE", "FARGATE_SPOT"], item.capacity_provider)])
    error_message = "capacity_provider_strategy[*].capacity_provider must be \"FARGATE\" or \"FARGATE_SPOT\"."
  }

  validation {
    condition     = length(distinct(var.capacity_provider_strategy[*].capacity_provider)) == length(var.capacity_provider_strategy)
    error_message = "capacity_provider_strategy[*].capacity_provider must be different in each item."
  }

  validation {
    condition     = alltrue([for item in var.capacity_provider_strategy : item.base >= 0 && item.base <= 100000])
    error_message = "capacity_provider_strategy[*].base must be between 0 and 100000."
  }

  validation {
    condition     = alltrue([for item in var.capacity_provider_strategy : item.weight >= 0 && item.weight <= 1000])
    error_message = "capacity_provider_strategy[*].weight must be between 0 and 1000."
  }

  validation {
    condition     = length([for item in var.capacity_provider_strategy : item if item.base > 0]) <= 1
    error_message = "capacity_provider_strategy[*].base must be above 0 in at most one item."
  }
}

variable "command" {
  description = "Command and arguments the container runs in place of the ones of the image, such as `[\"python\", \"-m\", \"orders.worker\"]`. It replaces the `CMD` of the image and keeps its `ENTRYPOINT`. Leave it empty to run the image as it is."
  type        = list(string)
  default     = []
  nullable    = false
}

variable "environment_variables" {
  description = "Environment variables of the container. Whoever can read the task definition can read them: a value that must not be seen goes in `secrets`."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for value in values(var.environment_variables) : value != null && value != ""])
    error_message = "environment_variables[*] must not be empty. ECS drops a variable without a value, and the task definition would be recreated on every plan."
  }

  validation {
    condition     = length(setintersection(keys(var.environment_variables), keys(var.secrets))) == 0
    error_message = "environment_variables must not have a name that is also in secrets."
  }
}

variable "secrets" {
  description = <<-EOT
    Environment variables whose values are secrets, from the name of the variable to the ARN of a Secrets Manager secret or of a Parameter Store parameter. For a single key of a secret in JSON, add `:<key>::` to its ARN.

    ECS reads the values when a task starts, with the execution role, which must be allowed to read them. A task that is already running keeps the old value.
  EOT
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition = alltrue([
      for arn in values(var.secrets) :
      can(regex("^arn:aws[a-z-]*:(secretsmanager:[a-z0-9-]+:[0-9]{12}:secret:|ssm:[a-z0-9-]+:[0-9]{12}:parameter/).+$", arn))
    ])
    error_message = "secrets[*] must be the ARN of a Secrets Manager secret or of a Parameter Store parameter, such as \"arn:aws:ssm:us-east-1:123456789012:parameter/orders/api-token\"."
  }
}

variable "health_check" {
  description = <<-EOT
    Command ECS runs inside the container, again and again, to know whether it is healthy, or null to have none. ECS stops an unhealthy task and starts another in its place. It ignores the `HEALTHCHECK` of the image. `service_discovery` requires one.

    - `command`: `["CMD", ...]` to run a program with its arguments, or `["CMD-SHELL", "..."]` to run a line in the shell of the image. The container is healthy when it exits with 0.
    - `interval`: time between two runs, from 5 to 300 seconds. Defaults to 30.
    - `timeout`: time a run has to end before it counts as a failure, from 2 to 60 seconds. Defaults to 5.
    - `retries`: number of failures in a row that make the container unhealthy, from 1 to 10. Defaults to 3.
    - `start_period`: time the container has to start, from 1 to 300 seconds, in which a failure does not count. Defaults to null, which gives it none.
  EOT
  type = object({
    command      = list(string)
    interval     = optional(number, 30)
    timeout      = optional(number, 5)
    retries      = optional(number, 3)
    start_period = optional(number)
  })
  default = null

  validation {
    condition     = var.health_check == null ? true : length(var.health_check.command) >= 2 && contains(["CMD", "CMD-SHELL"], try(var.health_check.command[0], ""))
    error_message = "health_check.command must start with \"CMD\" or \"CMD-SHELL\", followed by the command, such as [\"CMD-SHELL\", \"curl -f http://localhost:8080/ || exit 1\"]."
  }

  validation {
    condition     = var.health_check == null ? true : var.health_check.interval >= 5 && var.health_check.interval <= 300
    error_message = "health_check.interval must be between 5 and 300 seconds."
  }

  validation {
    condition     = var.health_check == null ? true : var.health_check.timeout >= 2 && var.health_check.timeout <= 60
    error_message = "health_check.timeout must be between 2 and 60 seconds."
  }

  validation {
    condition     = var.health_check == null ? true : var.health_check.retries >= 1 && var.health_check.retries <= 10
    error_message = "health_check.retries must be between 1 and 10."
  }

  validation {
    condition     = try(var.health_check.start_period, null) == null ? true : var.health_check.start_period >= 1 && var.health_check.start_period <= 300
    error_message = "health_check.start_period must be between 1 and 300 seconds, or null to have none."
  }
}

variable "port" {
  description = "TCP port the container listens on, published with a name, or null to publish none. It opens nothing in the network by itself: the security groups decide what reaches the tasks. `load_balancer.security_group` opens it to a load balancer, and `service_discovery.security_group` to what calls the service without one."
  type        = number
  default     = null

  validation {
    condition     = var.port == null ? true : var.port >= 1 && var.port <= 65535 && floor(var.port) == var.port
    error_message = "port must be a whole number from 1 to 65535, or null."
  }
}

variable "stop_timeout" {
  description = "Time the container has to end when its task is stopped, in seconds, from 2 to 120. ECS asks it to end with a `SIGTERM`, and kills it when the time is over."
  type        = number
  default     = 30
  nullable    = false

  validation {
    condition     = var.stop_timeout >= 2 && var.stop_timeout <= 120
    error_message = "stop_timeout must be between 2 and 120 seconds."
  }
}

variable "readonly_root_filesystem" {
  description = "Whether the disk of the container is read-only, except for `writable_paths`. Set to false for an application that must write elsewhere."
  type        = bool
  default     = true
  nullable    = false
}

variable "writable_paths" {
  description = <<-EOT
    Paths the container can write to while its disk is read-only, with the size of each one in MiB. They are not used when `readonly_root_filesystem` is false.

    Each path is kept in memory: what is written there takes space from `memory`, disappears with the task, and hides what the image has in that path. The given map replaces the whole default, so repeat `/tmp` to keep it, or set `{}` to have none.
  EOT
  type        = map(number)
  default     = { "/tmp" = 64 }
  nullable    = false

  validation {
    condition     = alltrue([for path in keys(var.writable_paths) : can(regex("^/.+", path))])
    error_message = "writable_paths must have only absolute paths, below the root, such as \"/tmp\"."
  }

  validation {
    condition     = alltrue([for size in values(var.writable_paths) : size >= 1 && floor(size) == size])
    error_message = "writable_paths[*] must be a size in MiB, as a whole number of 1 or more."
  }

  validation {
    condition     = sum(concat([0], values(var.writable_paths))) < var.memory
    error_message = "writable_paths must have sizes that add up to less than memory, because the paths are kept in the memory of the task."
  }
}

variable "enable_execute_command" {
  description = "Whether ECS Exec can open a terminal in the container, always as root. The introduction of the module lists what it needs. Only tasks that start after the change accept it."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.enable_execute_command || !var.readonly_root_filesystem
    error_message = "enable_execute_command needs readonly_root_filesystem = false, because AWS does not support ECS Exec on a read-only disk."
  }

  validation {
    condition     = !var.enable_execute_command || var.task_role_arn != null
    error_message = "enable_execute_command needs task_role_arn, with a role that has the ssmmessages permissions of ECS Exec."
  }
}

variable "log_retention_in_days" {
  description = "Time CloudWatch keeps the logs of the container, in days: 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288 or 3653. Set to 0 to keep them forever."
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

variable "log_kms_key_arn" {
  description = "ARN of the KMS key that encrypts the logs, or null for the encryption of CloudWatch. The policy of the key must let the CloudWatch Logs service use it, as `logs.<region>.amazonaws.com`, or the log group is not created."
  type        = string
  default     = null

  validation {
    condition     = var.log_kms_key_arn == null ? true : can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.log_kms_key_arn))
    error_message = "log_kms_key_arn must be the ARN of a KMS key, and not of an alias, such as \"arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555\", or null."
  }
}

variable "assign_public_ip" {
  description = "Whether each task gets a public IP address, which it needs in a public subnet to pull the image and to reach AWS."
  type        = bool
  default     = false
  nullable    = false
}

variable "security_group_ids" {
  description = "IDs of existing security groups for the tasks, at least one unless `security_group` is set. Together, the groups must let the tasks out to where the image is, or the tasks never start."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = length(var.security_group_ids) >= 1 || var.security_group != null
    error_message = "security_group_ids must have at least one security group, unless security_group is set. Without any, ECS would use the default group of the VPC."
  }
}

variable "security_group" {
  description = <<-EOT
    Security group that the module creates for this service alone, or null to create none. The tasks use it along with the ones of `security_group_ids`.

    - `vpc_id`: ID of the VPC of the subnets.
    - `egress_rules`: where the tasks may connect to, which has to include where the image is. Set to `{}` to let nothing out.
    - `ingress_rules`: who may connect to the tasks. Defaults to none. The group of `load_balancer.security_group` and the one of `service_discovery.security_group` need no rule here.

    A rule is identified in the state by its key. To rename a key, use `terraform state mv` first: AWS refuses a rule equal to one that the group already has. Each rule has exactly one of the last four attributes:

    - `description`: what the rule is for.
    - `ip_protocol`: `tcp`, `udp`, `icmp`, `icmpv6`, the number of another protocol, or `-1` for all of them.
    - `from_port`: first port, or the type with ICMP. Leave it out with `-1`.
    - `to_port`: last port, included, or the code with ICMP. Leave it out with `-1`.
    - `cidr_ipv4`: range of IPv4 addresses, such as `10.0.0.0/16`.
    - `cidr_ipv6`: range of IPv6 addresses, such as `fd00:1234::/32`.
    - `prefix_list_id`: ID of a prefix list, such as the one AWS keeps with the addresses of S3 in the region.
    - `referenced_security_group_id`: ID of another security group, for the resources that use it.
  EOT
  type = object({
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
    ingress_rules = optional(map(object({
      description                  = optional(string)
      ip_protocol                  = string
      from_port                    = optional(number)
      to_port                      = optional(number)
      cidr_ipv4                    = optional(string)
      cidr_ipv6                    = optional(string)
      prefix_list_id               = optional(string)
      referenced_security_group_id = optional(string)
    })), {})
  })
  default = null

  validation {
    condition = var.security_group == null ? true : alltrue([
      for rule in var.security_group.egress_rules :
      length(compact([rule.cidr_ipv4, rule.cidr_ipv6, rule.prefix_list_id, rule.referenced_security_group_id])) == 1
    ])
    error_message = "security_group.egress_rules[*] must have exactly one of cidr_ipv4, cidr_ipv6, prefix_list_id and referenced_security_group_id."
  }

  validation {
    condition = var.security_group == null ? true : alltrue([
      for rule in var.security_group.ingress_rules :
      length(compact([rule.cidr_ipv4, rule.cidr_ipv6, rule.prefix_list_id, rule.referenced_security_group_id])) == 1
    ])
    error_message = "security_group.ingress_rules[*] must have exactly one of cidr_ipv4, cidr_ipv6, prefix_list_id and referenced_security_group_id."
  }
}

variable "autoscaling" {
  description = <<-EOT
    Scales the number of tasks between a minimum and a maximum, or null to keep `desired_count`. It needs at least one target: `cpu_target`, `memory_target`, `requests_target`, `queue` or `queue_steps`. With more than one, tasks are added when any of them asks for it, and removed only when all of them allow it.

    - `min_capacity`: lowest number of tasks, of 0 or more. A new service starts with it. With 0, only `queue_steps` starts a task again in a service that got to none, because the other targets measure its running tasks.
    - `max_capacity`: highest number of tasks, of 1 or more.
    - `cpu_target`: average CPU use to keep, as a percentage of `cpu`, from 1 to 100.
    - `memory_target`: average memory use to keep, as a percentage of `memory`, from 1 to 100.
    - `requests_target`: average number of requests per minute to keep for each task, above 0: 600 is 10 per second. It needs `load_balancer.rule`, because only an Application Load Balancer counts them. With a `min_capacity` of 0, a service without requests can get to no tasks, and new requests do not start one again.
    - `queue`: keeps the messages that wait in an SQS queue at `backlog_per_task` for each task, which is what AWS recommends for most workers. It always pays for at least one task: it needs a `min_capacity` of 1 or more.
      - `name`: name of the queue, in the account and region of the service.
      - `backlog_per_task`: messages that can wait for each task, above 0. Divide the wait that is acceptable by the time a task takes with one message: 10 seconds by 0.1 second is 100.
    - `queue_steps`: adds tasks in steps as an SQS queue grows, and removes them when it is empty. It excludes the other targets, and is the one that lets a worker have no tasks while there is no work. Starting again takes a few minutes, or up to 15 if the queue went unused for more than six hours, because SQS stops measuring it.
      - `name`: name of the queue, in the account and region of the service.
      - `scale_out`: steps, in ascending order of `messages`. Each one goes up to where the next one starts.
        - `messages`: number of messages waiting that starts the step, of 1 or more. With a minimum of 0, a queue that never reaches the first step is never consumed.
        - `add`: number of tasks that the step adds, of 1 or more. It adds them again after each `scale_out_cooldown` while the queue stays there.
    - `scale_in_cooldown`: seconds to wait after removing tasks before removing more. Defaults to 300.
    - `scale_out_cooldown`: seconds to wait after adding tasks before adding more. Defaults to 60.

    With `queue_steps`, tasks are removed one at a time, once the queue has been empty for five minutes in a row, counting the messages in progress. It is normal for the alarm that removes them, `<name>-queue-in`, to stay in alarm while the queue is empty. With `queue`, they are removed as the backlog falls, even with messages in progress. Either way, a task can be stopped in the middle of a message, which goes back to the queue. `stop_timeout` gives the task more time to finish.

    Turning the scaling on or off recreates a service that already exists, unless there is a `moved` block, which the introduction of the module shows. It also says which permission the first scaling of an account takes.
  EOT
  type = object({
    min_capacity    = number
    max_capacity    = number
    cpu_target      = optional(number)
    memory_target   = optional(number)
    requests_target = optional(number)
    queue = optional(object({
      name             = string
      backlog_per_task = number
    }))
    queue_steps = optional(object({
      name      = string
      scale_out = list(object({ messages = number, add = number }))
    }))
    scale_in_cooldown  = optional(number, 300)
    scale_out_cooldown = optional(number, 60)
  })
  default = null

  validation {
    condition     = var.autoscaling == null ? true : var.autoscaling.min_capacity >= 0 && floor(var.autoscaling.min_capacity) == var.autoscaling.min_capacity
    error_message = "autoscaling.min_capacity must be a whole number, of 0 or more."
  }

  validation {
    condition     = var.autoscaling == null ? true : var.autoscaling.max_capacity >= 1 && floor(var.autoscaling.max_capacity) == var.autoscaling.max_capacity
    error_message = "autoscaling.max_capacity must be a whole number, of 1 or more."
  }

  validation {
    condition     = var.autoscaling == null ? true : var.autoscaling.max_capacity >= var.autoscaling.min_capacity
    error_message = "autoscaling.max_capacity must not be less than autoscaling.min_capacity."
  }

  validation {
    condition     = var.autoscaling == null ? true : var.autoscaling.cpu_target != null || var.autoscaling.memory_target != null || var.autoscaling.requests_target != null || var.autoscaling.queue != null || var.autoscaling.queue_steps != null
    error_message = "autoscaling must have cpu_target, memory_target, requests_target, queue or queue_steps."
  }

  validation {
    condition     = try(var.autoscaling.cpu_target >= 1 && var.autoscaling.cpu_target <= 100, true)
    error_message = "autoscaling.cpu_target must be between 1 and 100, as a percentage."
  }

  validation {
    condition     = try(var.autoscaling.memory_target >= 1 && var.autoscaling.memory_target <= 100, true)
    error_message = "autoscaling.memory_target must be between 1 and 100, as a percentage."
  }

  validation {
    condition     = try(var.autoscaling.requests_target > 0, true)
    error_message = "autoscaling.requests_target must be above 0."
  }

  validation {
    condition     = var.autoscaling == null ? true : var.autoscaling.requests_target == null ? true : var.load_balancer == null ? false : var.load_balancer.rule != null
    error_message = "autoscaling.requests_target requires load_balancer.rule. A Network Load Balancer has no metric of requests, and with target_group_arn the module does not know the load balancer."
  }

  validation {
    condition     = var.autoscaling == null ? true : var.autoscaling.queue == null ? true : var.autoscaling.min_capacity >= 1
    error_message = "autoscaling.min_capacity must be at least 1 with queue: the backlog is divided by the running tasks, so a service without any would never start one again. queue_steps works with 0."
  }

  validation {
    condition     = var.autoscaling == null ? true : var.autoscaling.queue == null ? true : can(regex("^[0-9A-Za-z_-]+(\\.fifo)?$", var.autoscaling.queue.name))
    error_message = "autoscaling.queue.name must be the name of an SQS queue, and not its URL or ARN."
  }

  validation {
    condition     = var.autoscaling == null ? true : var.autoscaling.queue == null ? true : try(var.autoscaling.queue.backlog_per_task > 0, false)
    error_message = "autoscaling.queue.backlog_per_task must be above 0."
  }

  validation {
    condition     = try(var.autoscaling.queue_steps == null || (var.autoscaling.cpu_target == null && var.autoscaling.memory_target == null && var.autoscaling.requests_target == null && var.autoscaling.queue == null), true)
    error_message = "autoscaling.queue_steps must be the only target: cpu_target, memory_target, requests_target and queue could remove tasks while the queue still has messages."
  }

  validation {
    condition     = var.autoscaling == null ? true : var.autoscaling.queue_steps == null ? true : can(regex("^[0-9A-Za-z_-]+(\\.fifo)?$", var.autoscaling.queue_steps.name))
    error_message = "autoscaling.queue_steps.name must be the name of an SQS queue, and not its URL or ARN."
  }

  validation {
    condition     = var.autoscaling == null ? true : var.autoscaling.queue_steps == null ? true : try(length(var.autoscaling.queue_steps.scale_out) >= 1 && alltrue([for step in var.autoscaling.queue_steps.scale_out : step.messages >= 1 && floor(step.messages) == step.messages]), false)
    error_message = "autoscaling.queue_steps.scale_out must have at least one step, with messages as a whole number of 1 or more in each one."
  }

  validation {
    condition     = var.autoscaling == null ? true : var.autoscaling.queue_steps == null ? true : var.autoscaling.queue_steps.scale_out == null ? true : try(alltrue([for index, step in var.autoscaling.queue_steps.scale_out : index == 0 ? true : step.messages > var.autoscaling.queue_steps.scale_out[index - 1].messages]), false)
    error_message = "autoscaling.queue_steps.scale_out[*].messages must grow from each step to the next."
  }

  validation {
    condition     = var.autoscaling == null ? true : var.autoscaling.queue_steps == null ? true : var.autoscaling.queue_steps.scale_out == null ? true : try(alltrue([for step in var.autoscaling.queue_steps.scale_out : step.add >= 1 && floor(step.add) == step.add]), false)
    error_message = "autoscaling.queue_steps.scale_out[*].add must be a whole number of tasks, of 1 or more."
  }
}

variable "load_balancer" {
  description = <<-EOT
    Puts the service behind a load balancer created outside the module, or null to have none. It requires `port`, and exactly one of `target_group_arn`, `rule` and `listener`:

    - `target_group_arn`: ARN of a target group of yours, of an Application or a Network Load Balancer, with the target type `ip`. The module creates nothing for it. The target group must be attached to the load balancer, by a listener or a listener rule, before the service is created. If it is not, the creation fails after 4 minutes of retries. When the same configuration creates that listener or rule, put it in the `depends_on` of the `module` block.
    - `rule`: puts the service behind an Application Load Balancer. The module creates the target group and the rule that leads to it, and the service only after both. The rule needs `hosts`, `paths` or both, with up to 5 values in all, which is a limit of AWS.
      - `listener_arn`: ARN of the listener that receives the rule.
      - `hosts`: domains the service answers for, such as `orders.example.com` or `*.orders.example.com`. Defaults to any.
      - `paths`: paths the service answers for, such as `/orders` or `/orders/*`, which reach the container as they are. Defaults to any.
      - `priority`: place of the rule in the listener, from 1 to 50000, where the lowest number is tried first. Defaults to null, which puts a new rule after all the others. That is enough when each service has its own host, and rules that overlap need a number.
      - `certificate`: certificate for the domains of this service, which the module adds to the ones of the listener. The load balancer chooses among them by the domain the client asks for, and only uses the default one of the listener when no other fits. So leave this out when the default one already covers the domains. It only makes sense in an HTTPS listener, and a load balancer takes up to 25 besides the default ones. Defaults to null, which adds none. A certificate that several services use, such as a wildcard one, belongs to the listener: if two services add it, the first one to go away takes it from the other.
        - `arn`: ARN of a certificate from ACM, already issued and in the region of the load balancer, such as the `arn` of the `acm-certificate` module, or of a server certificate from IAM.
    - `listener`: puts the service behind a Network Load Balancer, where each port serves a single service. The module creates the target group and the listener that leads to it, and the service only after both.
      - `load_balancer_arn`: ARN of the load balancer that receives the listener.
      - `port`: port of the load balancer that the clients connect to, which no other listener of it can have. It can differ from the `port` variable.
      - `protocol`: `TCP`, which passes on what it receives, or `TLS`, which decrypts it in the load balancer. Defaults to `TCP`. A change from `TLS` to `TCP` fails, because the provider still sends the security policy. Apply it with the option `-replace='module.<name>.aws_lb_listener.this[0]'`.
      - `certificate_arn`: ARN of the certificate of the listener: one from ACM, already issued and in the region of the load balancer, such as the `arn` of the `acm-certificate` module, or a server certificate from IAM. An RSA key can have up to 3072 bits. Required with `TLS`, and only for it.
      - `ssl_policy`: security policy, which says the TLS versions and the ciphers that the listener accepts. Defaults to `ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09`, the one AWS recommends, with TLS 1.2 and 1.3. Only used with `TLS`.
      - `preserve_client_ip`: whether the container sees the IP address of the client, and not the one of the load balancer. Defaults to false. With true, a service can no longer call itself through the same load balancer.

    The next attributes are for the target group that the module creates, and are left out with `target_group_arn`:

    - `vpc_id`: ID of the VPC of the subnets. Defaults to the one of the `security_group` variable. Take it from the VPC, and not from the load balancer: when a load balancer is replaced, its VPC is unknown in the plan, which would then try to create the same target group again, and fail.
    - `security_group`: security group of the load balancer. With it, the module writes the two rules that let the traffic through on `port`: from the load balancer in the group of the service, and to the service in the group of the load balancer. AWS refuses a rule equal to one that the group already has, so do not write these two yourself. Defaults to null, which writes none. It needs the `security_group` variable: with the groups of `security_group_ids`, the rules are yours.
      - `id`: ID of the security group. The group can be created in the same apply.
    - `protocol`: `HTTP`, or `HTTPS` for a container that only speaks HTTPS, whose certificate is not verified. Defaults to `HTTP`. Only with `rule`.
    - `protocol_version`: `HTTP1`, `HTTP2` or `GRPC`. Defaults to `HTTP1`. The other two need an HTTPS listener. Only with `rule`.
    - `deregistration_delay`: time, in seconds, that an old task has to end its requests before it is stopped, from 0 to 3600. Defaults to 30 with `rule`, and to 120 with `listener`. A deployment cuts off a connection that lasts longer.
    - `health_check`: how the load balancer checks each task, on `port`. With `rule`, it uses `protocol`. With `listener`, it only checks that the port accepts a connection, unless `path` is given, which makes it an HTTP request.
      - `path`: path it asks for. With `rule`, defaults to `/`, or to `/AWS.ALB/healthcheck` with `GRPC`. With `listener`, defaults to none.
      - `matcher`: codes of a healthy answer, such as `200`, `200,301` or `200-299`, from 200 to 499, or up to 599 with `listener`, where it needs `path`. Defaults to `200`. With `GRPC`, the codes go from 0 to 99, and the default is `12`.
      - `interval`: time between two checks, from 5 to 300 seconds. Defaults to 10.
      - `timeout`: time a check has to be answered, from 2 to 120 seconds, and less than `interval`. Defaults to 5.
      - `healthy_threshold`: successes in a row that bring a task back, from 2 to 10. Defaults to 2.
      - `unhealthy_threshold`: failures in a row that take a task out, from 2 to 10. Defaults to 3. ECS then starts another in its place.

    This one is for any target group:

    - `health_check_grace_period_seconds`: time, in seconds, that ECS ignores the failed health checks of a task that has just started. Defaults to 60.

    The load balancer must have a subnet in every availability zone of `subnet_ids`. A task in a zone that it does not have never passes the health check.

    A change of `protocol`, of `protocol_version` or of the VPC replaces the target group, and the service stops answering for 1 to 3 minutes, until its new tasks pass the health check. So does a change from one of the three forms to another. A change of `port` is a deployment like any other, unless `wait_for_steady_state` is false: the rules of the two security groups then close the old port before the old tasks leave.

    A service that goes from `target_group_arn` to `rule` or `listener` may already let the load balancer in, with a rule of yours in `ingress_rules` of the `security_group` variable. With `load_balancer.security_group`, the module writes the same rule, and AWS refuses it while yours exists. Take yours out, and say that the two are the same in a `moved` block next to the call of the module, from `module.<name>.aws_vpc_security_group_ingress_rule.this["<key>"]` to `module.<name>.aws_vpc_security_group_ingress_rule.load_balancer["<port>"]`. A rule of yours in the group of the load balancer goes, in the same way, to `module.<name>.aws_vpc_security_group_egress_rule.load_balancer["<port>"]`.
  EOT
  type = object({
    target_group_arn = optional(string)
    rule = optional(object({
      listener_arn = string
      hosts        = optional(list(string), [])
      paths        = optional(list(string), [])
      priority     = optional(number)
      certificate  = optional(object({ arn = string }))
    }))
    listener = optional(object({
      load_balancer_arn  = string
      port               = number
      protocol           = optional(string, "TCP")
      certificate_arn    = optional(string)
      ssl_policy         = optional(string, "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09")
      preserve_client_ip = optional(bool, false)
    }))
    vpc_id               = optional(string)
    security_group       = optional(object({ id = string }))
    protocol             = optional(string)
    protocol_version     = optional(string)
    deregistration_delay = optional(number)
    health_check = optional(object({
      path                = optional(string)
      matcher             = optional(string)
      interval            = optional(number, 10)
      timeout             = optional(number, 5)
      healthy_threshold   = optional(number, 2)
      unhealthy_threshold = optional(number, 3)
    }))
    health_check_grace_period_seconds = optional(number, 60)
  })
  default = null

  validation {
    condition     = var.load_balancer == null ? true : var.port != null
    error_message = "load_balancer requires port, which receives the traffic of the target group."
  }

  validation {
    condition     = var.load_balancer == null ? true : length([for form in [var.load_balancer.target_group_arn, var.load_balancer.rule, var.load_balancer.listener] : form if form != null]) == 1
    error_message = "load_balancer must have exactly one of target_group_arn, rule and listener: a target group that already exists, or the rule or the listener that leads to the one the module creates."
  }

  validation {
    condition     = var.load_balancer == null ? true : var.load_balancer.target_group_arn == null ? true : can(regex("^arn:aws[a-z-]*:elasticloadbalancing:[a-z0-9-]+:[0-9]{12}:targetgroup/.+$", var.load_balancer.target_group_arn))
    error_message = "load_balancer.target_group_arn must be the ARN of a target group, such as \"arn:aws:elasticloadbalancing:us-east-1:123456789012:targetgroup/orders/73e2d6bc24d8a067\", or null."
  }

  validation {
    condition = var.load_balancer == null ? true : var.load_balancer.target_group_arn == null ? true : (
      var.load_balancer.vpc_id == null && var.load_balancer.security_group == null &&
      var.load_balancer.deregistration_delay == null && var.load_balancer.health_check == null
    )
    error_message = "load_balancer.vpc_id, load_balancer.security_group, load_balancer.deregistration_delay and load_balancer.health_check must be left out with target_group_arn. They are for the target group that the module creates, and whoever created the existing one takes care of them."
  }

  validation {
    condition     = var.load_balancer == null ? true : var.load_balancer.rule != null || (var.load_balancer.protocol == null && var.load_balancer.protocol_version == null)
    error_message = "load_balancer.protocol and load_balancer.protocol_version must be left out without rule, because only a target group of an Application Load Balancer that the module creates uses them."
  }

  validation {
    condition     = var.load_balancer == null ? true : var.load_balancer.rule == null && var.load_balancer.listener == null ? true : var.load_balancer.vpc_id != null || var.security_group != null
    error_message = "load_balancer.vpc_id must be the ID of the VPC of the subnets with rule or listener, unless security_group is set, which already has it."
  }

  validation {
    condition     = var.load_balancer == null ? true : var.load_balancer.security_group == null || var.security_group != null
    error_message = "load_balancer.security_group requires security_group. The module only writes the rules when it creates the group of the service: with the groups of security_group_ids, the rules between them and the load balancer are yours."
  }

  validation {
    condition     = var.load_balancer == null ? true : var.load_balancer.security_group == null ? true : var.load_balancer.security_group.id != null
    error_message = "load_balancer.security_group.id must be the ID of the security group of the load balancer. To have no rule written, leave out the whole load_balancer.security_group."
  }

  validation {
    condition     = var.load_balancer == null ? true : var.load_balancer.rule == null ? true : can(regex("^arn:aws[a-z-]*:elasticloadbalancing:[a-z0-9-]+:[0-9]{12}:listener/app/.+$", var.load_balancer.rule.listener_arn))
    error_message = "load_balancer.rule.listener_arn must be the ARN of a listener of an Application Load Balancer, such as \"arn:aws:elasticloadbalancing:us-east-1:123456789012:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2\". A null usually comes from a load balancer that does not have the listener, such as the output https_listener_arn of a load-balancer module without https."
  }

  validation {
    condition     = try(length(var.load_balancer.rule.hosts) + length(var.load_balancer.rule.paths) >= 1, true)
    error_message = "load_balancer.rule must have hosts, paths or both."
  }

  validation {
    condition     = try(var.load_balancer.rule.priority >= 1 && var.load_balancer.rule.priority <= 50000 && floor(var.load_balancer.rule.priority) == var.load_balancer.rule.priority, true)
    error_message = "load_balancer.rule.priority must be a whole number from 1 to 50000, or null."
  }

  validation {
    condition = var.load_balancer == null ? true : var.load_balancer.rule == null ? true : var.load_balancer.rule.certificate == null ? true : can(
      regex("^arn:aws[a-z-]*:(acm:[a-z0-9-]+:[0-9]{12}:certificate|iam::[0-9]{12}:server-certificate)/.+$", var.load_balancer.rule.certificate.arn)
    )
    error_message = "load_balancer.rule.certificate.arn must be the ARN of an ACM certificate or of an IAM server certificate. To add none, leave out the whole load_balancer.rule.certificate."
  }

  validation {
    condition     = var.load_balancer == null ? true : var.load_balancer.listener == null ? true : can(regex("^arn:aws[a-z-]*:elasticloadbalancing:[a-z0-9-]+:[0-9]{12}:loadbalancer/net/.+$", var.load_balancer.listener.load_balancer_arn))
    error_message = "load_balancer.listener.load_balancer_arn must be the ARN of a Network Load Balancer, such as \"arn:aws:elasticloadbalancing:us-east-1:123456789012:loadbalancer/net/main/50dc6c495c0c9188\"."
  }

  validation {
    condition     = var.load_balancer == null ? true : var.load_balancer.listener == null ? true : try(var.load_balancer.listener.port >= 1 && var.load_balancer.listener.port <= 65535 && floor(var.load_balancer.listener.port) == var.load_balancer.listener.port, false)
    error_message = "load_balancer.listener.port must be a whole number from 1 to 65535."
  }

  validation {
    condition     = try(contains(["TCP", "TLS"], var.load_balancer.listener.protocol), true)
    error_message = "load_balancer.listener.protocol must be \"TCP\" or \"TLS\"."
  }

  validation {
    condition     = try((var.load_balancer.listener.protocol == "TLS") == (var.load_balancer.listener.certificate_arn != null), true)
    error_message = "load_balancer.listener.certificate_arn must be given with protocol \"TLS\", and left out with \"TCP\", which passes on what it receives without decrypting it."
  }

  validation {
    condition     = try(length(regexall("^arn:aws[a-z-]*:(acm:[a-z0-9-]+:[0-9]{12}:certificate|iam::[0-9]{12}:server-certificate)/.+$", var.load_balancer.listener.certificate_arn)) == 1, true)
    error_message = "load_balancer.listener.certificate_arn must be the ARN of an ACM certificate or of an IAM server certificate."
  }

  validation {
    condition     = try(contains(["HTTP", "HTTPS"], coalesce(var.load_balancer.protocol, "HTTP")), true)
    error_message = "load_balancer.protocol must be \"HTTP\" or \"HTTPS\"."
  }

  validation {
    condition     = try(contains(["HTTP1", "HTTP2", "GRPC"], coalesce(var.load_balancer.protocol_version, "HTTP1")), true)
    error_message = "load_balancer.protocol_version must be \"HTTP1\", \"HTTP2\" or \"GRPC\"."
  }

  validation {
    condition     = try(var.load_balancer.deregistration_delay >= 0 && var.load_balancer.deregistration_delay <= 3600, true)
    error_message = "load_balancer.deregistration_delay must be between 0 and 3600 seconds."
  }

  validation {
    condition     = try(startswith(var.load_balancer.health_check.path, "/"), true)
    error_message = "load_balancer.health_check.path must start with a slash."
  }

  validation {
    condition = try(
      length(regexall("^[0-9]+([,-][0-9]+)*$", var.load_balancer.health_check.matcher)) == 1 && alltrue([
        for code in regexall("[0-9]+", var.load_balancer.health_check.matcher) :
        var.load_balancer.protocol_version == "GRPC" ? tonumber(code) <= 99 : tonumber(code) >= 200 && tonumber(code) <= (var.load_balancer.listener == null ? 499 : 599)
      ]),
      true
    )
    error_message = "load_balancer.health_check.matcher must have codes or ranges of codes, such as \"200\", \"200,301\" or \"200-299\": from 200 to 499, up to 599 with listener, or from 0 to 99 with protocol_version \"GRPC\"."
  }

  validation {
    condition     = try(var.load_balancer.listener == null || var.load_balancer.health_check.matcher == null || var.load_balancer.health_check.path != null, true)
    error_message = "load_balancer.health_check.matcher requires load_balancer.health_check.path with listener. Without a path, the health check is over TCP, where there is no code."
  }

  validation {
    condition     = try(var.load_balancer.health_check.interval >= 5 && var.load_balancer.health_check.interval <= 300, true)
    error_message = "load_balancer.health_check.interval must be between 5 and 300 seconds."
  }

  validation {
    condition     = try(var.load_balancer.health_check.timeout >= 2 && var.load_balancer.health_check.timeout <= 120, true)
    error_message = "load_balancer.health_check.timeout must be between 2 and 120 seconds."
  }

  validation {
    condition     = try(var.load_balancer.health_check.timeout < var.load_balancer.health_check.interval, true)
    error_message = "load_balancer.health_check.timeout must be less than load_balancer.health_check.interval."
  }

  validation {
    condition     = try(var.load_balancer.health_check.healthy_threshold >= 2 && var.load_balancer.health_check.healthy_threshold <= 10, true)
    error_message = "load_balancer.health_check.healthy_threshold must be between 2 and 10."
  }

  validation {
    condition     = try(var.load_balancer.health_check.unhealthy_threshold >= 2 && var.load_balancer.health_check.unhealthy_threshold <= 10, true)
    error_message = "load_balancer.health_check.unhealthy_threshold must be between 2 and 10."
  }
}

variable "service_discovery" {
  description = <<-EOT
    Registers each task in AWS Cloud Map, where what calls the service finds it without a load balancer, such as an HTTP API of the `api-gateway` module, or null to register none. It requires `port` and `health_check`, and a `name` that is a DNS label.

    The module creates a Cloud Map service with the name of the service and an SRV record, which has the address and the port of each task. ECS adds the tasks that start, and takes out the ones that stop or fail the `health_check`. Turning it on in a service that already exists starts a deployment.

    During a deployment, requests can get a 503 for a few seconds: ECS stops an old task right after it takes it out of Cloud Map, while what calls the service, such as the API, still has its address. To lose fewer requests, have the application answer for a while after the `SIGTERM`, with a `stop_timeout` long enough for that. A service that cannot lose any goes behind a load balancer, with `load_balancer`.

    - `namespace_id`: ID of a private DNS namespace of Cloud Map, such as the output `namespace_id` of the `ecs-cluster` module. An HTTP namespace does not work.
    - `security_group`: security group of what calls the service, such as the output `vpc_link_security_group_id` of the `api-gateway` module. With it, the module writes the two rules that let the traffic through on `port`: into the group of the service, and out of the one of the caller. AWS refuses a rule equal to one that the group already has, so do not write these two yourself. Defaults to null, which writes none. It needs the `security_group` variable: with the groups of `security_group_ids`, the rules are yours.
      - `id`: ID of the security group. The group can be created in the same apply.
  EOT
  type = object({
    namespace_id   = string
    security_group = optional(object({ id = string }))
  })
  default = null

  validation {
    condition     = var.service_discovery == null ? true : var.port != null
    error_message = "service_discovery requires port, with which each task is registered."
  }

  validation {
    condition     = var.service_discovery == null ? true : var.health_check != null
    error_message = "service_discovery requires health_check: without it, a task gets requests before it is ready, and keeps getting them after it hangs."
  }

  # This rule about name is not in the variable name, because what reads a variable waits for all that
  # its conditions cite. Almost every resource reads name, and would wait for the group of the caller:
  # two services that call each other would make a cycle.
  validation {
    condition     = var.service_discovery == null ? true : can(regex("^[0-9A-Za-z]([0-9A-Za-z-]{0,61}[0-9A-Za-z])?$", var.name))
    error_message = "service_discovery requires a name that is a DNS label, because it names the record of the tasks: up to 63 letters, digits and hyphens, with a letter or digit at both ends and no underscore."
  }

  validation {
    condition     = var.service_discovery == null ? true : can(regex("^ns-[a-z0-9]+$", var.service_discovery.namespace_id))
    error_message = "service_discovery.namespace_id must be the ID of a private DNS namespace, such as \"ns-e4anhexample0004\". A null usually comes from a cluster without service_discovery, whose output namespace_id is null."
  }

  validation {
    condition     = var.service_discovery == null ? true : var.service_discovery.security_group == null || var.security_group != null
    error_message = "service_discovery.security_group requires security_group. The module only writes the rules when it creates the group of the service: with the groups of security_group_ids, the rules between them and the callers are yours."
  }

  validation {
    condition     = var.service_discovery == null ? true : var.service_discovery.security_group == null ? true : var.service_discovery.security_group.id != null
    error_message = "service_discovery.security_group.id must be the ID of the security group of what calls the service. To have no rule written, leave out the whole service_discovery.security_group."
  }
}

variable "wait_for_steady_state" {
  description = "Whether the apply waits, for up to 20 minutes, until the deployment ends, and fails if the new tasks do not stay up. With false, it ends as soon as ECS accepts the change, and a deployment that fails later goes unnoticed. With `load_balancer.security_group`, false also makes a change of `port` close the old port before the old tasks leave: the load balancer stops reaching them, and does not reach the ones that a rollback starts either. The same goes for what calls the service with `service_discovery.security_group`."
  type        = bool
  default     = true
  nullable    = false
}

variable "tags" {
  description = "Tags of the service, of its task definition, of its log group, of its image repository, of its security group, of its Cloud Map service, of its target group, of its listener rule, of its listener, of its scaling target and of its alarms, but not of the rules of the security groups. ECS copies them to the tasks."
  type        = map(string)
  default     = {}
  nullable    = false
}
