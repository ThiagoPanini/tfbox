variable "name" {
  description = "Name of the secret, unique in the account and region. It accepts slashes, as in `orders/production`. Do not end it with a hyphen and six characters, as in `orders-config`: AWS ends the ARN of every secret like that, and whoever writes an ARN without this end may reach another secret."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z/_+=.@-]{1,512}$", var.name))
    error_message = "name must have from 1 to 512 letters, digits and the characters /_+=.@-"
  }
}

variable "description" {
  description = "Description of the secret, of up to 2048 characters."
  type        = string
  default     = ""
  nullable    = false

  validation {
    condition     = length(var.description) <= 2048
    error_message = "description must have at most 2048 characters."
  }
}

variable "keys" {
  description = <<-EOT
    Keys of the secret, by name, which is also the name of the environment variable in `ecs_secrets`. Each one takes its value from one place:

    - `{}`: written outside, on the console or with a command. The module never writes it and does not know if it is there. Terraform ignores an attribute that it does not know, so a misspelled one also ends up here.
    - `generated`: drawn by the module. `{}` draws 32 letters and digits. Each value has at least one lower case letter, one upper case letter and one digit, and one of the symbols if there is any.
      - `length`: number of characters, from 16 to 4096. 32 by default.
      - `special_characters`: symbols to draw as well, such as `-_`. None by default.
      - `version`: change it to draw another value. A text of any kind, `"1"` by default. Changing `length` or `special_characters` also draws another one.
    - `given`: received from `values`.
      - `version`: change it to write another value. A text of any kind, `"1"` by default. When a resource creates the value, the ID of that resource is a good version.

    Change the `version` of a key to draw or write it again, and never use `-replace` on its `aws_secretsmanager_secret_version.key`: the new version takes the label of the old one, so the apply writes the value and then fails, when it removes that label from the old one. The next apply succeeds: it destroys the old version, which has nothing left to remove.

    The keys that are `generated` or `given` are at most 8, because AWS accepts 20 labels in a secret and each of them takes up to two, and a secret with `replicas` takes none of them. The ones written outside have no limit of their own, only the 64 KB of the value of the secret. With no key at all, the secret is created empty, for a text without keys that is written outside, and that is read by `arn`.
  EOT
  type = map(object({
    generated = optional(object({
      length             = optional(number, 32)
      special_characters = optional(string, "")
      version            = optional(string, "1")
    }))
    given = optional(object({
      version = optional(string, "1")
    }))
  }))
  default  = {}
  nullable = false

  validation {
    condition     = !anytrue([for key in keys(var.keys) : !can(regex("^[A-Za-z_][0-9A-Za-z_]{0,127}$", key))])
    error_message = "The names in keys must be names of environment variables, with up to 128 letters, digits and underscores, not starting with a digit."
  }

  validation {
    condition     = !anytrue([for source in values(var.keys) : source.generated != null && source.given != null])
    error_message = "keys[*] takes its value from one place: set generated, given or, to write it outside, none of them."
  }

  validation {
    condition     = length([for source in values(var.keys) : source if source.generated != null || source.given != null]) <= 8
    error_message = "keys must have at most 8 keys with generated or given. Put the others in another secret."
  }

  validation {
    condition = !anytrue([
      for source in values(var.keys) : source.generated == null ? false : (
        source.generated.length < 16 || source.generated.length > 4096 || floor(source.generated.length) != source.generated.length
      )
    ])
    error_message = "keys[*].generated.length must be a whole number from 16 to 4096."
  }

  validation {
    condition = !anytrue([
      for source in values(var.keys) : source.generated == null ? false :
      !can(regex("^[!-/:-@\\[-`{-~]*$", source.generated.special_characters))
    ])
    error_message = "keys[*].generated.special_characters must only have ASCII symbols, such as \"-_!\": letters and digits are always drawn."
  }
}

variable "values" {
  description = <<-EOT
    Values of the keys that have `given`, by name. The variable is ephemeral: Terraform keeps it neither in the state nor in a saved plan, and it accepts what an ephemeral resource reads. A value that a resource creates also stays in the state of that resource.

    A value is only needed to be written: when the key is new or its `version` changes, in the plan and in the apply, and again in the apply of a saved plan. A `null` counts as a value that was not given. Without a new `version`, a new value is ignored, and Terraform does not warn. A value that is missing makes the plan fail. When the secret itself is new, or the `module` block has `depends_on`, the failure may only come in the middle of the apply, with other keys already written: apply again with the value.
  EOT
  type        = map(string)
  default     = {}
  nullable    = false
  ephemeral   = true

  validation {
    condition     = !anytrue([for key in keys(var.values) : try(var.keys[key].given == null, true)])
    error_message = "values only takes the keys that have given in keys."
  }

  validation {
    condition     = !anytrue([for value in values(var.values) : value == ""])
    error_message = "values must not have an empty text. Leave out the keys that are not going to be written."
  }
}

variable "encryption" {
  description = <<-EOT
    Encryption of the secret, with the key that AWS manages (`aws/secretsmanager`) by default, which has no monthly cost.

    - `kms_key_arn`: ARN of the KMS key that replaces it, which another account needs to read the secret. Whoever reads the secret then needs `kms:Decrypt` on the key too. Removing the attribute does not bring back the key of AWS: set it to `alias/aws/secretsmanager`, and keep it there, because removing it after that shows as a change in every plan.
  EOT
  type = object({
    kms_key_arn = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition = (
      var.encryption.kms_key_arn == null ? true : (
        var.encryption.kms_key_arn == "alias/aws/secretsmanager" ||
        can(regex("^arn:[^:]+:kms:[^:]+:[0-9]{12}:key/", var.encryption.kms_key_arn))
      )
    )
    error_message = "encryption.kms_key_arn must be the ARN of a KMS key or, to go back to the key of AWS, alias/aws/secretsmanager."
  }
}

variable "recovery_window_in_days" {
  description = "Days in which a deleted secret can still be restored, from 7 to 30. Until they are over, no other secret can have its name. With 0, it is deleted at once, for good. Only the last value applied counts, so apply a change before destroying the secret."
  type        = number
  default     = 30
  nullable    = false

  validation {
    condition     = var.recovery_window_in_days == 0 || (var.recovery_window_in_days >= 7 && var.recovery_window_in_days <= 30)
    error_message = "recovery_window_in_days must be from 7 to 30 or, to delete the secret at once, 0."
  }
}

variable "access_policy" {
  description = <<-EOT
    Access policy of the secret, or null to leave the access to IAM policies only, which is enough inside of the account. A policy that opens the secret to the public is refused. Set exactly one attribute.

    - `json`: policy document. It may refer to the outputs of this module, such as `arn`. With `replicas`, use `*` as the resource: each replica gets a copy of the policy, and its ARN has another region.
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

variable "replicas" {
  description = <<-EOT
    Copies of the secret in other regions, by the name of the region, such as `{ us-west-2 = {} }`. AWS keeps them up to date, and each one costs as much as a secret.

    Only a secret without `generated` and `given` keys takes them: Terraform keeps each of those keys in a version with a label of its own, and in a test the labels written after a replica was created did not show up in it. To have the keys written outside in another region, give them a secret of their own, with another call of the module.

    - `kms_key_arn`: ARN of a KMS key of that region, which replaces the key that AWS manages there.
  EOT
  type = map(object({
    kms_key_arn = optional(string)
  }))
  default  = {}
  nullable = false

  validation {
    condition     = !anytrue([for region in keys(var.replicas) : !can(regex("^[a-z]{2,}(-[a-z]+)+-[0-9]$", region))])
    error_message = "The names in replicas must be regions, such as us-west-2."
  }

  validation {
    condition = !anytrue([
      for region, replica in var.replicas : replica.kms_key_arn == null ? false :
      !can(regex("^arn:[^:]+:kms:${region}:[0-9]{12}:key/", replica.kms_key_arn))
    ])
    error_message = "replicas[*].kms_key_arn must be the ARN of a KMS key of the region of the replica."
  }

  validation {
    condition     = length(var.replicas) == 0 || !anytrue([for source in values(var.keys) : source.generated != null || source.given != null])
    error_message = "replicas cannot be used with generated or given keys: a replica may not get the label of a version written after it. Copy a secret whose keys are all written outside."
  }
}

variable "rotation" {
  description = <<-EOT
    Function that replaces from time to time the keys written outside, or null for none. It does not reach the keys that Terraform writes, so it is refused when `keys` has keys and none of them is written outside. The function has to follow [the four steps of Secrets Manager](https://docs.aws.amazon.com/secretsmanager/latest/userguide/rotate-secrets_lambda-functions.html), and its role has to read and write the secret. It starts from the current value, so turn it on after the first one is written.

    - `lambda`: the function, as an object with its `arn`. It takes the whole `lambda-function` module.
    - `lambda_permission`: whether the module allows Secrets Manager to invoke the function for this secret. True by default. Set it to false if the function already allows it.
    - `schedule_expression`: when to replace them, such as `rate(30 days)`, the default, or a `cron` expression, in UTC. At least 4 hours apart.
    - `duration`: hours in which the function may run, from the scheduled time on, such as `3h`. Without it, AWS decides.
    - `rotate_immediately`: whether turning the rotation on, or changing its schedule, also replaces the keys at once. False by default, and AWS still invokes the function once, to test it.

    AWS gives up a rotation when Terraform writes a key while it runs.
  EOT
  type = object({
    lambda              = object({ arn = string })
    lambda_permission   = optional(bool, true)
    schedule_expression = optional(string, "rate(30 days)")
    duration            = optional(string)
    rotate_immediately  = optional(bool, false)
  })
  default = null

  validation {
    condition = var.rotation == null ? true : can(regex(
      "^arn:[^:]+:lambda:[^:]+:[0-9]{12}:function:[^:]+(:[A-Za-z0-9_-]+)?$", var.rotation.lambda.arn
    ))
    error_message = "rotation.lambda.arn must be the ARN of a function, or of a version or an alias of it other than $LATEST."
  }

  validation {
    condition = var.rotation == null ? true : can(regex(
      "^(rate\\([1-9][0-9]* (hours?|days?)\\)|cron\\(.+\\))$", var.rotation.schedule_expression
    ))
    error_message = "rotation.schedule_expression must be a rate in hours or days, such as rate(30 days), or a cron expression, such as cron(0 8 1 * ? *)."
  }

  validation {
    condition     = var.rotation == null ? true : var.rotation.duration == null ? true : can(regex("^([1-9]|1[0-9]|2[0-4])h$", var.rotation.duration))
    error_message = "rotation.duration must be from 1h to 24h."
  }

  validation {
    condition = var.rotation == null ? true : (
      length(var.keys) == 0 || anytrue([for source in values(var.keys) : source.generated == null && source.given == null])
    )
    error_message = "rotation only replaces keys written outside, and keys has none. To replace the ones that Terraform writes, change their version."
  }
}

variable "tags" {
  description = "Tags of the secret, which its replicas also get."
  type        = map(string)
  default     = {}
  nullable    = false
}
