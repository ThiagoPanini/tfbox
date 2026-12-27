locals {
  # From the warmest to the coldest, with the days that an object must stay in each one before the next.
  storage_classes = [
    { name = "STANDARD_IA", days = 30 },
    { name = "INTELLIGENT_TIERING", days = 1 },
    { name = "ONEZONE_IA", days = 30 },
    { name = "GLACIER_IR", days = 90 },
    { name = "GLACIER", days = 90 },
    { name = "DEEP_ARCHIVE", days = 0 },
  ]
}

variable "name" {
  description = <<-EOT
    Full name of the bucket, from 3 to 63 lowercase letters, digits, hyphens and dots, which no other AWS account may be using. Changing it creates another bucket and deletes this one, which AWS refuses while it has objects.

    A name that ends with your account ID, the region and `-an`, such as `photos-123456789012-us-east-1-an`, is created in the namespace of your account: nobody else can take it, not even after you delete the bucket. It leaves fewer characters for your part, 37 in `us-east-1` and 34 in `ca-central-1`, shows the account ID in every direct link to the bucket, and does not exist in `me-south-1` and `me-central-1`.
  EOT
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9.-]{1,61}[a-z0-9]$", var.name))
    error_message = "name must have from 3 to 63 characters, only lowercase letters, digits, hyphens and dots, and start and end with a letter or a digit."
  }

  validation {
    condition = !anytrue([
      strcontains(var.name, ".."),
      can(regex("^([0-9]{1,3}\\.){3}[0-9]{1,3}$", var.name)),
      can(regex("^(xn--|sthree-|amzn-s3-demo-)", var.name)),
      can(regex("(-s3alias|--ol-s3|\\.mrap|--x-s3|--table-s3)$", var.name)),
    ])
    error_message = "name must not have two dots in a row, be an IP address, or use what AWS reserves: the prefixes xn--, sthree- and amzn-s3-demo-, and the suffixes -s3alias, --ol-s3, .mrap, --x-s3 and --table-s3."
  }

  validation {
    condition     = !endswith(var.name, "-an") || can(regex(local.account_namespace_format, var.name))
    error_message = "name must only end with -an in the format of the namespace of the account, which AWS reserves it for: your part, the 12 digits of the account ID, the region and -an, such as photos-123456789012-us-east-1-an."
  }
}

variable "force_destroy" {
  description = "Whether deleting the bucket also deletes everything in it: objects, old versions and what `GOVERNANCE` mode locks. It covers a change of `name`, which deletes the bucket too. It only counts after an apply that sets it: turn it on, apply, and only then delete the bucket."
  type        = bool
  default     = false
  nullable    = false
}

variable "encryption" {
  description = <<-EOT
    Encryption of the new objects, with the keys managed by S3 (SSE-S3) by default, which cost nothing. S3 always encrypts, and the bucket refuses objects encrypted with a key that only the client has (SSE-C).

    - `kms_key_arn`: ARN of the KMS key that replaces the ones managed by S3. Whoever reads or writes in the bucket also needs permission to use the key, and KMS charges for its requests. Application Load Balancers and the access log of S3 do not write to a bucket with a key.
    - `bucket_key`: whether S3 keeps a key of the bucket for a while to call KMS less often, which costs less. True by default, and only used with `kms_key_arn`.
  EOT
  type = object({
    kms_key_arn = optional(string)
    bucket_key  = optional(bool, true)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.encryption.kms_key_arn == null ? true : can(regex("^arn:[^:]+:kms:[^:]+:[0-9]{12}:key/", var.encryption.kms_key_arn))
    error_message = "encryption.kms_key_arn must be the ARN of a KMS key, and not its ID or an alias."
  }
}

variable "versioning" {
  description = <<-EOT
    Versions of the objects, which bring back one that was deleted or overwritten.

    - `enabled`: set to false to keep no versions. Where the module had versioning on, that only stops new ones: the old ones stay, and still leave as `noncurrent_retention_days` says. In an imported bucket, apply first with versioning on.
    - `noncurrent_retention_days`: days that a version is kept after it is deleted or overwritten, 35 by default, or 0 to keep it forever. An old version costs as much as an object, so an object that expires after 90 days takes up space for 35 more. In a bucket that only takes logs, turn versioning off.
  EOT
  type = object({
    enabled                   = optional(bool, true)
    noncurrent_retention_days = optional(number, 35)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.versioning.noncurrent_retention_days >= 0 && floor(var.versioning.noncurrent_retention_days) == var.versioning.noncurrent_retention_days
    error_message = "versioning.noncurrent_retention_days must be a whole number of days, or 0 to keep the old versions forever."
  }
}

variable "incomplete_upload_retention_days" {
  description = "Days after which the parts of an upload that did not finish are deleted, or 0 to keep them forever. They are paid for, and no listing of the objects shows them."
  type        = number
  default     = 7
  nullable    = false

  validation {
    condition     = var.incomplete_upload_retention_days >= 0 && floor(var.incomplete_upload_retention_days) == var.incomplete_upload_retention_days
    error_message = "incomplete_upload_retention_days must be a whole number of days, or 0 to keep the parts forever."
  }
}

variable "lifecycle_rules" {
  description = <<-EOT
    Lifecycle rules, which delete objects or move them to a cheaper storage class. They are also for what is already in the bucket. The key is the ID of the rule, and `defaults` is taken by the one of the module. Each change of the rules takes about a minute to apply.

    Every rule says which objects it takes: at least one of `prefix`, `tags`, `larger_than_bytes` and `smaller_than_bytes`, where an object must meet all that are given, or `all_objects = true` alone.

    - `enabled`: set to false to stop the rule without deleting it from the code.
    - `all_objects`: true for a rule that takes every object of the bucket.
    - `prefix`: start of the object keys, such as `logs/`.
    - `tags`: tags that the object must have.
    - `larger_than_bytes` and `smaller_than_bytes`: exclusive limits of the object size. S3 moves no object smaller than 128 KB to another class, unless the rule has one of them, or two conditions or more: the provider then writes a limit of 0 bytes, which also leaves the empty objects out of the rule. Where there are many small objects, give `larger_than_bytes`, because S3 charges for each one it moves.
    - `expire_after_days`: days after the upload when the object is deleted, from 1. With versioning, it becomes an old version, and leaves the bucket when those expire.
    - `transitions`: storage class => days after the upload when the object moves to it, from 0. The classes, from the warmest to the coldest, are `STANDARD_IA`, `INTELLIGENT_TIERING`, `ONEZONE_IA`, `GLACIER_IR`, `GLACIER` and `DEEP_ARCHIVE`. An object only moves to a colder one, 30 days after `STANDARD_IA` or `ONEZONE_IA` and 90 after `GLACIER_IR` or `GLACIER`, and never from `ONEZONE_IA` to `GLACIER_IR`. `{ INTELLIGENT_TIERING = 0 }` works as the default class of the objects.
    - `noncurrent_versions`: what to do with the old versions, counting from the day they are deleted or overwritten.
      - `expire_after_days`: days after which they are deleted, from 1.
      - `keep_newest`: how many of the newest ones to keep of each object, from 1 to 100, no matter their age. It needs `expire_after_days`.
      - `transitions`: storage class => days, from 1, with the same classes and order.

    Between two rules for the same version, S3 follows the shorter one. To keep some versions for longer than `versioning.noncurrent_retention_days`, set it to 0 and write one rule for each part of the bucket.
  EOT
  type = map(object({
    enabled            = optional(bool, true)
    all_objects        = optional(bool, false)
    prefix             = optional(string)
    tags               = optional(map(string), {})
    larger_than_bytes  = optional(number)
    smaller_than_bytes = optional(number)
    expire_after_days  = optional(number)
    transitions        = optional(map(number), {})
    noncurrent_versions = optional(object({
      expire_after_days = optional(number)
      keep_newest       = optional(number)
      transitions       = optional(map(number), {})
    }), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition     = !contains(keys(var.lifecycle_rules), "defaults")
    error_message = "lifecycle_rules must not have the name \"defaults\", which is the one of the rule of the module."
  }

  # Terraform drops in silence an attribute that the type does not have. Without this, a rule with
  # "prefx" would delete the whole bucket.
  validation {
    condition = !anytrue([
      for rule in var.lifecycle_rules :
      rule.prefix == "" || rule.all_objects == (rule.prefix != null || length(rule.tags) > 0 || rule.larger_than_bytes != null || rule.smaller_than_bytes != null)
    ])
    error_message = "lifecycle_rules[*] must say which objects it takes: at least one of prefix, which cannot be empty, tags, larger_than_bytes and smaller_than_bytes, or all_objects = true alone. Check the names of the attributes: Terraform ignores one that does not exist."
  }

  validation {
    condition = !anytrue([
      for rule in var.lifecycle_rules :
      rule.expire_after_days == null && length(rule.transitions) == 0 && rule.noncurrent_versions.expire_after_days == null && length(rule.noncurrent_versions.transitions) == 0
    ])
    error_message = "lifecycle_rules[*] must have at least one of expire_after_days, transitions, noncurrent_versions.expire_after_days and noncurrent_versions.transitions. Check the names of the attributes: Terraform ignores one that does not exist."
  }

  validation {
    condition = !anytrue([
      for rule in var.lifecycle_rules : anytrue([
        for days in [rule.expire_after_days, rule.noncurrent_versions.expire_after_days] : days == null ? false : days < 1 || floor(days) != days
      ])
    ])
    error_message = "lifecycle_rules[*].expire_after_days and noncurrent_versions.expire_after_days must be whole numbers of days, from 1."
  }

  validation {
    condition = !anytrue([
      for rule in var.lifecycle_rules : anytrue([
        for class in concat(keys(rule.transitions), keys(rule.noncurrent_versions.transitions)) : !contains(local.storage_classes[*].name, class)
      ])
    ])
    error_message = "lifecycle_rules[*].transitions and noncurrent_versions.transitions must have as keys \"STANDARD_IA\", \"INTELLIGENT_TIERING\", \"ONEZONE_IA\", \"GLACIER_IR\", \"GLACIER\" or \"DEEP_ARCHIVE\"."
  }

  validation {
    condition = !anytrue([
      for rule in var.lifecycle_rules : anytrue(concat(
        [for days in values(rule.transitions) : days == null ? true : days < 0 || floor(days) != days],
        [for days in values(rule.noncurrent_versions.transitions) : days == null ? true : days < 1 || floor(days) != days],
      ))
    ])
    error_message = "lifecycle_rules[*].transitions must have whole numbers of days, from 0, and noncurrent_versions.transitions, from 1."
  }

  validation {
    condition = !anytrue([
      for rule in var.lifecycle_rules : anytrue([
        for transitions in [rule.transitions, rule.noncurrent_versions.transitions] : anytrue([
          for position, warm in local.storage_classes : anytrue([
            for cold in slice(local.storage_classes, position + 1, length(local.storage_classes)) :
            try(transitions[cold.name] < transitions[warm.name] + warm.days, false)
          ])
        ])
      ])
    ])
    error_message = "lifecycle_rules[*].transitions and noncurrent_versions.transitions must go to a colder class on a later day: at least 30 days after \"STANDARD_IA\" or \"ONEZONE_IA\", and 90 after \"GLACIER_IR\" or \"GLACIER\"."
  }

  validation {
    condition = !anytrue([
      for rule in var.lifecycle_rules : anytrue([
        for transitions in [rule.transitions, rule.noncurrent_versions.transitions] : length(setintersection(keys(transitions), ["ONEZONE_IA", "GLACIER_IR"])) == 2
      ])
    ])
    error_message = "lifecycle_rules[*].transitions and noncurrent_versions.transitions must not have both \"ONEZONE_IA\" and \"GLACIER_IR\": S3 does not move objects from the first to the second."
  }

  validation {
    condition = !anytrue([
      for rule in var.lifecycle_rules : anytrue(concat(
        [for days in values(rule.transitions) : try(rule.expire_after_days <= days, false)],
        [for days in values(rule.noncurrent_versions.transitions) : try(rule.noncurrent_versions.expire_after_days <= days, false)],
      ))
    ])
    error_message = "lifecycle_rules[*].expire_after_days must be later than the last of transitions, and noncurrent_versions.expire_after_days, later than the last of noncurrent_versions.transitions."
  }

  validation {
    condition = !anytrue([
      for rule in var.lifecycle_rules : rule.noncurrent_versions.keep_newest == null ? false : (
        rule.noncurrent_versions.expire_after_days == null ||
        rule.noncurrent_versions.keep_newest < 1 || rule.noncurrent_versions.keep_newest > 100 ||
        floor(rule.noncurrent_versions.keep_newest) != rule.noncurrent_versions.keep_newest
      )
    ])
    error_message = "lifecycle_rules[*].noncurrent_versions.keep_newest must be a whole number from 1 to 100, and needs noncurrent_versions.expire_after_days."
  }

  validation {
    condition = !anytrue([
      for rule in var.lifecycle_rules : anytrue([
        try(rule.larger_than_bytes < 0 || floor(rule.larger_than_bytes) != rule.larger_than_bytes, false),
        try(rule.smaller_than_bytes < 1 || floor(rule.smaller_than_bytes) != rule.smaller_than_bytes, false),
        try(rule.smaller_than_bytes <= rule.larger_than_bytes, false),
      ])
    ])
    error_message = "lifecycle_rules[*].larger_than_bytes must be a whole number from 0, and smaller_than_bytes, one from 1 that is greater than larger_than_bytes."
  }

  # The rule of the module would delete those versions first, with versioning off too. A rule that is off deletes nothing.
  validation {
    condition = var.versioning.noncurrent_retention_days == 0 ? true : !anytrue([
      for rule in var.lifecycle_rules : rule.enabled && anytrue(concat(
        [rule.noncurrent_versions.keep_newest != null, try(rule.noncurrent_versions.expire_after_days > var.versioning.noncurrent_retention_days, false)],
        [for days in values(rule.noncurrent_versions.transitions) : try(days >= var.versioning.noncurrent_retention_days, false)],
      ))
    ])
    error_message = "lifecycle_rules[*].noncurrent_versions must not keep versions for longer than versioning.noncurrent_retention_days, which deletes them first: no expire_after_days above it, no keep_newest and no transition on that day or later. To keep them, set versioning.noncurrent_retention_days to 0 and write one rule for each part of the bucket."
  }
}

variable "object_lock" {
  description = <<-EOT
    Lock that keeps every version of an object from being deleted or overwritten for a period, or null for none. It requires versioning. **A lock cannot be turned off**: AWS keeps it in the bucket for good, and setting this back to null only removes the default period, for the new objects. Versioning can no longer be turned off either.

    - `mode`: `GOVERNANCE`, the default, which anyone with the permission `s3:BypassGovernanceRetention` can undo, or `COMPLIANCE`, which nobody undoes before the date, not even the root user of the account. The bucket and what it costs then stay until the last object is free.
    - `days` or `years`: default period of each new object, up to 36500 days or 100 years. With neither, as in `{}`, the lock is on and only holds the objects written with a period of their own.

    The lock is for the versions: a deletion still hides the object behind a delete marker. A bucket with a lock does not take the access log of S3.
  EOT
  type = object({
    mode  = optional(string, "GOVERNANCE")
    days  = optional(number)
    years = optional(number)
  })
  default = null

  validation {
    condition     = var.object_lock == null ? true : var.versioning.enabled
    error_message = "object_lock requires versioning. Leave versioning.enabled out."
  }

  validation {
    condition     = var.object_lock == null ? true : contains(["GOVERNANCE", "COMPLIANCE"], var.object_lock.mode)
    error_message = "object_lock.mode must be \"GOVERNANCE\" or \"COMPLIANCE\"."
  }

  validation {
    condition     = var.object_lock == null ? true : var.object_lock.days == null || var.object_lock.years == null
    error_message = "object_lock must have at most one of days and years."
  }

  validation {
    condition     = var.object_lock == null ? true : var.object_lock.mode != "COMPLIANCE" || var.object_lock.days != null || var.object_lock.years != null
    error_message = "object_lock.mode = \"COMPLIANCE\" requires days or years: the mode is the one of the default period, and without it would lock nothing."
  }

  validation {
    condition = var.object_lock == null ? true : (
      try(var.object_lock.days >= 1 && var.object_lock.days <= 36500 && floor(var.object_lock.days) == var.object_lock.days, true) &&
      try(var.object_lock.years >= 1 && var.object_lock.years <= 100 && floor(var.object_lock.years) == var.object_lock.years, true)
    )
    error_message = "object_lock.days must be a whole number from 1 to 36500, and object_lock.years from 1 to 100."
  }
}

variable "require_tls" {
  description = "Whether the bucket refuses requests without HTTPS."
  type        = bool
  default     = true
  nullable    = false
}

variable "access_policies" {
  description = <<-EOT
    Policy documents of the bucket, added to what the module writes. Each one has its own owner, such as a distribution or a partner account, and the key is yours and only identifies it. Set exactly one attribute.

    - `json`: policy document. It may refer to the `arn` output of this module, and never to `ready`, which waits for the policy.
    - `file`: path of a file with the policy document.

    Only the `Statement` of each document counts, as a list or as a single object, and it reaches AWS as it was written. Each `Sid` must be the only one in the whole policy, which has at most 20 KB. AWS refuses a policy that opens the bucket to the public, and a `Resource` that is not this bucket or its objects, such as `*`.
  EOT
  type = map(object({
    json = optional(string)
    file = optional(string)
  }))
  default  = {}
  nullable = false

  # The checks ask whether some document breaks them, with anytrue, and not whether all pass, with
  # alltrue: alltrue answers nothing once it meets a document that is only known at the apply, such as
  # one with the ARN of a new distribution, and would leave the mistakes of the others for the apply.
  validation {
    condition     = !anytrue([for policy in var.access_policies : (policy.json == null) == (policy.file == null)])
    error_message = "access_policies[*] must have either json or file."
  }

  validation {
    condition = !anytrue([
      for policy in var.access_policies :
      (policy.json == null) != (policy.file == null) && !can(jsondecode(policy.file == null ? policy.json : file(policy.file)).Statement)
    ])
    error_message = "access_policies[*] must be a policy document in JSON, with Statement. With file, the file must exist before the plan."
  }
}

variable "log_delivery" {
  description = <<-EOT
    AWS services that write their logs in this bucket, or null for none. The module writes what each one needs in the policy, only for the logs of the given accounts. Give `ready`, and not `name`, to what turns the log on in the same apply: a load balancer tests that it can write, and `ready` waits for the policy.

    - `sources`: one or more of:
      - `application_load_balancer`: the access, connection and health check logs of an Application Load Balancer.
      - `network_load_balancer`: the access log of a Network Load Balancer.
      - `cloudfront`: the standard log (v2) of a distribution. The legacy one needs ACLs, which the bucket has off.
      - `vpc_flow_logs`: the flow logs of a VPC, a subnet or a network interface.
      - `cloudtrail`: the events of a trail of one of the accounts. The one of an organization writes in another path, and needs a document in `access_policies`.
      - `s3_server_access`: the access log of other buckets in the same region, which they turn on with `logs`.
    - `account_ids`: IDs of the accounts whose logs are accepted, by default only the account that applies. A given list replaces the default, so it must include that account if its logs also come here.

    `application_load_balancer` and `s3_server_access` do not write to a bucket with `encryption.kms_key_arn`, and `s3_server_access` does not write to one with `object_lock`. For the others, the key policy must let the service use the key.
  EOT
  type = object({
    sources     = set(string)
    account_ids = optional(set(string))
  })
  default = null

  validation {
    condition = var.log_delivery == null ? true : try(length(var.log_delivery.sources) > 0 && length(setsubtract(var.log_delivery.sources, [
      "application_load_balancer", "network_load_balancer", "cloudfront", "vpc_flow_logs", "cloudtrail", "s3_server_access"
    ])) == 0, false)
    error_message = "log_delivery.sources must have at least one of \"application_load_balancer\", \"network_load_balancer\", \"cloudfront\", \"vpc_flow_logs\", \"cloudtrail\" and \"s3_server_access\", and nothing else."
  }

  validation {
    condition = var.log_delivery == null ? true : var.log_delivery.account_ids == null ? true : (
      length(var.log_delivery.account_ids) > 0 && !anytrue([for id in var.log_delivery.account_ids : !can(regex("^[0-9]{12}$", id))])
    )
    error_message = "log_delivery.account_ids must have at least one account ID, of 12 digits. Leave it out for the account that applies."
  }

  validation {
    condition = var.log_delivery == null || var.encryption.kms_key_arn == null ? true : try(
      length(setintersection(var.log_delivery.sources, ["application_load_balancer", "s3_server_access"])) == 0, false
    )
    error_message = "log_delivery.sources must not have \"application_load_balancer\" or \"s3_server_access\" with encryption.kms_key_arn: they only write to a bucket encrypted with SSE-S3."
  }

  validation {
    condition     = var.log_delivery == null || var.object_lock == null ? true : try(!contains(var.log_delivery.sources, "s3_server_access"), false)
    error_message = "log_delivery.sources must not have \"s3_server_access\" with object_lock: S3 does not write access logs to a bucket with a lock."
  }
}

variable "cors_rules" {
  description = <<-EOT
    Which sites a browser lets use the bucket directly, such as to upload a file with a presigned URL. The key names the rule. It gives nobody access: the request still needs a signature or a permission.

    - `allowed_origins`: sites, as the browser sends them: with the scheme, without a path or a slash at the end, such as `https://app.example.com`. One `*` is accepted in each, and `*` alone is any site.
    - `allowed_methods`: one or more of `GET`, `HEAD`, `PUT`, `POST` and `DELETE`.
    - `allowed_headers`: headers that the browser may send, any by default.
    - `expose_headers`: headers of the answer that the code of the site may read, such as `ETag`, which a multipart upload needs.
    - `max_age_seconds`: seconds that the browser keeps the answer about the rule, 3600 by default.
  EOT
  type = map(object({
    allowed_origins = set(string)
    allowed_methods = set(string)
    allowed_headers = optional(set(string), ["*"])
    expose_headers  = optional(set(string), [])
    max_age_seconds = optional(number, 3600)
  }))
  default  = {}
  nullable = false

  # With anytrue, as in access_policies: an origin may only be known at the apply.
  validation {
    condition = !anytrue([
      for rule in var.cors_rules :
      rule.allowed_methods == null ? true : length(rule.allowed_methods) == 0 || length(setsubtract(rule.allowed_methods, ["GET", "HEAD", "PUT", "POST", "DELETE"])) > 0
    ])
    error_message = "cors_rules[*].allowed_methods must have at least one of \"GET\", \"HEAD\", \"PUT\", \"POST\" and \"DELETE\", and nothing else. S3 answers OPTIONS by itself."
  }

  validation {
    condition = !anytrue([
      for rule in var.cors_rules :
      rule.allowed_origins == null ? true : length(rule.allowed_origins) == 0 || anytrue([for origin in rule.allowed_origins : endswith(origin, "/")])
    ])
    error_message = "cors_rules[*].allowed_origins must have at least one origin, without a slash at the end, such as \"https://app.example.com\": the browser never sends one, and the rule would match nothing."
  }
}

variable "notifications" {
  description = <<-EOT
    Notifications of what happens to the objects, each one to a function, a queue or a topic. The key is the ID of the notification, of up to 36 letters, digits, hyphens and underscores. Set exactly one of `lambda`, `queue` and `topic`.

    - `events`: events that notify, by default every new object (`s3:ObjectCreated:*`). Others are `s3:ObjectRemoved:*`, `s3:ObjectRestore:*` and `s3:LifecycleExpiration:*`.
    - `prefix` and `suffix`: start and end of the object keys that notify, such as `images/` and `.jpg`, without wildcards. S3 compares them with the encoded key: write a space as `+`, and any other special character as in a URL, such as `%C3%A9`. By default, every object. Two notifications must not take the same event of the same object.
    - `lambda`: function to call, whose ARN may be the one of an alias, to call a stable version. The module writes the permission that lets S3 call it, only for this bucket. S3 does not wait for the function, and AWS drops the event after the third failure, unless the function has a destination for failures. For what cannot be lost, use `queue`.
    - `lambda_permission`: set to false to leave that permission out, for a function of another account, which has to give it.
    - `queue`: SQS queue that receives a message, whose policy lets `s3.amazonaws.com` send to it. A FIFO queue is not taken.
    - `topic`: SNS topic that receives a message, whose policy lets `s3.amazonaws.com` publish to it. A FIFO topic is not taken.

    Pass the whole module of the destination, as in `queue = module.jobs`. S3 tests each destination when the notifications are written, and this way they wait for the policy of the queue or of the topic. With `queue = { arn = module.jobs.arn }`, they do not, and the first apply may fail. The policy and the function can name the bucket by the outputs of this module, but then the module block takes no `depends_on` on them, which would close a cycle.

    - The module owns the whole configuration of notifications of the bucket. A resource outside it, for the same bucket, would undo this one in every apply.
    - With notifications, EventBridge only receives events with `eventbridge = true`. If something turned it on outside the module, such as the continuous backup of AWS Backup, it is turned off and stops without warning.
    - A function that writes in the same place that calls it calls itself forever, and is billed for it. Write under another prefix, or in another bucket.
    - A queue and a topic also receive a test message, `s3:TestEvent`, whenever the notifications change. It has no `Records`, and what reads the messages has to skip it.
    - A queue or a topic encrypted with a key that AWS manages, `alias/aws/sqs` or `alias/aws/sns`, receives nothing, and the apply fails with `Unable to validate the following destination configurations`. The second one is the default of the `sns-topic` module. Use a KMS key of yours, with a policy that lets `s3.amazonaws.com` use it, or `encryption = { enabled = false }` in the topic. The default encryption of the `sqs-queue` module works.
  EOT
  type = map(object({
    events            = optional(set(string), ["s3:ObjectCreated:*"])
    prefix            = optional(string, "")
    suffix            = optional(string, "")
    lambda            = optional(object({ arn = string }))
    lambda_permission = optional(bool, true)
    queue             = optional(object({ arn = string }))
    topic             = optional(object({ arn = string }))
  }))
  default  = {}
  nullable = false

  # The name goes in the ID of the permission of the function, which has up to 100 characters.
  validation {
    condition     = !anytrue([for name in keys(var.notifications) : !can(regex("^[A-Za-z0-9_-]{1,36}$", name))])
    error_message = "notifications must have names of up to 36 letters, digits, hyphens and underscores."
  }

  validation {
    condition = !anytrue([
      for n in var.notifications : length([for given in [n.lambda != null, n.queue != null, n.topic != null] : given if given]) != 1
    ])
    error_message = "notifications[*] must have exactly one of lambda, queue and topic."
  }

  validation {
    condition = !anytrue([
      for n in var.notifications : anytrue([
        n.lambda == null ? false : !can(regex("^arn:[^:]+:lambda:[^:]+:[0-9]{12}:function:[^:]+(:[A-Za-z0-9_-]+)?$", n.lambda.arn)),
        n.queue == null ? false : !can(regex("^arn:[^:]+:sqs:[^:]+:[0-9]{12}:[^:]+$", n.queue.arn)),
        n.topic == null ? false : !can(regex("^arn:[^:]+:sns:[^:]+:[0-9]{12}:[^:]+$", n.topic.arn)),
      ])
    ])
    error_message = "notifications[*].lambda.arn must be the ARN of a function, or of a version or an alias of it other than $LATEST, queue.arn, the one of an SQS queue, and topic.arn, the one of an SNS topic."
  }

  validation {
    condition = !anytrue([
      for n in var.notifications : anytrue([
        n.queue == null ? false : try(endswith(n.queue.arn, ".fifo"), false),
        n.topic == null ? false : try(endswith(n.topic.arn, ".fifo"), false),
      ])
    ])
    error_message = "notifications[*].queue and topic must not be FIFO: S3 only sends to standard ones. To reach a FIFO queue, set eventbridge = true and write a rule there."
  }

  validation {
    condition = !anytrue([
      for n in var.notifications :
      length(n.events) == 0 || anytrue([for event in n.events : !can(regex("^s3:[A-Za-z]+(:([A-Za-z]+|[*]))?$", event))])
    ])
    error_message = "notifications[*].events must have at least one event of S3, such as \"s3:ObjectCreated:*\" or \"s3:ObjectRemoved:Delete\"."
  }

  validation {
    condition     = !anytrue([for n in var.notifications : can(regex("[* ]", "${n.prefix}${n.suffix}"))])
    error_message = "notifications[*].prefix and suffix must not have \"*\", because S3 takes no wildcards there, nor a space, which S3 takes as \"+\"."
  }

  # Two filters may take the same object when one prefix starts with the other and one suffix ends with
  # the other. Two events meet when they are the same, or when the one with the wildcard starts the other.
  validation {
    condition = !anytrue([
      for a, x in var.notifications : anytrue([
        for b, y in var.notifications : a == b ? false : (
          (startswith(x.prefix, y.prefix) || startswith(y.prefix, x.prefix)) &&
          (endswith(x.suffix, y.suffix) || endswith(y.suffix, x.suffix)) &&
          anytrue([for e in x.events : anytrue([for f in y.events : e == f || (endswith(f, "*") && startswith(e, trimsuffix(f, "*")))])])
        )
      ])
    ])
    error_message = "notifications must not have two entries that take the same event of the same object, which S3 refuses whatever their destinations. Give them prefixes or suffixes that exclude each other, send them to a single topic, or set eventbridge = true."
  }
}

variable "eventbridge" {
  description = "Whether every event of the bucket also goes to the default event bus of EventBridge, where each team writes its own rules. EventBridge charges about US$ 1 per million of these events."
  type        = bool
  default     = false
  nullable    = false
}

variable "logs" {
  description = <<-EOT
    Access log of this bucket, written in another one, or null for none. It has the requests made to the objects, and may arrive hours later. S3 charges only for the space.

    - `bucket`: name of the other bucket, in the same region and account, which must accept the logs. In a bucket of this module, that is `log_delivery` with `s3_server_access`, and the name comes from `ready`.
    - `prefix`: what starts the name of every log object, the name of this bucket and a slash by default, so that several buckets can write in the same one. An empty string writes at the root.
  EOT
  type = object({
    bucket = string
    prefix = optional(string)
  })
  default = null

  validation {
    condition     = var.logs == null ? true : try(var.logs.bucket != var.name, false)
    error_message = "logs.bucket must be another bucket: writing the logs to this one would create more logs, without end."
  }
}

variable "replication" {
  description = <<-EOT
    Continuous copy of the objects in other buckets, or null for none. It requires versioning, here and in the other buckets, and only copies what is written after it is turned on. AWS charges for the space of the copies, for their requests and for the transfer to another region.

    - `role_arn`: ARN of the role that S3 (`s3.amazonaws.com`) assumes to copy. It needs:
      - in this bucket, `s3:GetReplicationConfiguration` and `s3:ListBucket`;
      - in its objects, `s3:GetObjectVersionForReplication`, `s3:GetObjectVersionAcl` and `s3:GetObjectVersionTagging`, and with `object_lock` also `s3:GetObjectRetention` and `s3:GetObjectLegalHold`;
      - in the objects of the other buckets, `s3:ReplicateObject`, `s3:ReplicateDelete` and `s3:ReplicateTags`, and with `account_id` also `s3:ObjectOwnerOverrideToBucketOwner` if ACLs are on there;
      - with KMS keys, `kms:Decrypt` in the one of this bucket, and `kms:Encrypt`, `kms:GenerateDataKey` and `kms:Decrypt` in the ones of the copies.
    - `rules`: one or more copies. When two rules take the same object to the same bucket, the one whose name comes last in alphabetical order counts.
      - `bucket_arn`: ARN of the other bucket. If a call of this module creates it, use `ready.arn`, which waits for its versioning. For another region, that call takes a provider of the region. With `object_lock` here, the other bucket needs a lock too.
      - `prefix`: only the objects whose name starts with it, all of them by default.
      - `storage_class`: class of the copies, by default the one of each object.
      - `kms_key_arn`: ARN of the KMS key for the copies of the objects that are encrypted with KMS here, in the region of the other bucket. S3 skips those objects without a word when the rule has no key, so every rule needs one when this bucket has `encryption.kms_key_arn`.
      - `account_id`: ID of the account of the other bucket, when it is not this one, which then owns the copies. The policy of that bucket must let the role write.
      - `delete_markers`: whether a deletion here also hides the copy. False by default, and the deletion of a version is never copied.
      - `time_control`: whether AWS commits to copy within 15 minutes, with metrics in CloudWatch of what is late. False by default. It costs US$ 0.015 more per GB.

    The first apply may fail with `MissingRequestBodyError: Request Body is empty`, an [intermittent defect of the provider](https://github.com/hashicorp/terraform-provider-aws/issues/48880). Apply again.
  EOT
  type = object({
    role_arn = string
    rules = map(object({
      bucket_arn     = string
      prefix         = optional(string, "")
      storage_class  = optional(string)
      kms_key_arn    = optional(string)
      account_id     = optional(string)
      delete_markers = optional(bool, false)
      time_control   = optional(bool, false)
    }))
  })
  default = null

  validation {
    condition     = var.replication == null ? true : var.versioning.enabled
    error_message = "replication requires versioning. Leave versioning.enabled out."
  }

  validation {
    condition     = var.replication == null ? true : try(length(var.replication.rules) > 0, false)
    error_message = "replication.rules must have at least one rule."
  }

  # With anytrue, as in access_policies: the ARN of a new bucket or key is only known at the apply.
  validation {
    condition     = var.replication == null ? true : try(!anytrue([for rule in var.replication.rules : !can(regex("^arn:[^:]+:s3:::[^/]+$", rule.bucket_arn))]), false)
    error_message = "replication.rules[*].bucket_arn must be the ARN of a bucket, without a path."
  }

  # Without the key, S3 skips the objects encrypted with KMS and says nothing.
  validation {
    condition     = var.replication == null || var.encryption.kms_key_arn == null ? true : try(!anytrue([for rule in var.replication.rules : rule.kms_key_arn == null]), false)
    error_message = "replication.rules[*].kms_key_arn is required with encryption.kms_key_arn: it is the key of the copies, in the region of their bucket."
  }
}

variable "transfer_acceleration" {
  description = "Whether the bucket also has an accelerated endpoint, `<name>.s3-accelerate.amazonaws.com`, for transfers from far away. Only what goes through it is accelerated, and charged: US$ 0.04 to 0.08 more per GB. The name of the bucket must not have dots."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.transfer_acceleration || !strcontains(var.name, ".")
    error_message = "transfer_acceleration requires a name without dots."
  }
}

variable "request_metrics" {
  description = <<-EOT
    Metrics of the requests in CloudWatch, such as errors and latency, one minute apart, for alarms. The key is the value of the `FilterId` dimension, with up to 64 letters, digits, dots, hyphens and underscores. Each entry costs up to about US$ 4.80 per month.

    - `prefix`: only the objects whose name starts with it.
    - `tags`: only the objects with all of these tags.

    An entry with neither, such as `{ EntireBucket = {} }`, measures the whole bucket.
  EOT
  type = map(object({
    prefix = optional(string, "")
    tags   = optional(map(string), {})
  }))
  default  = {}
  nullable = false

  validation {
    condition     = !anytrue([for name in keys(var.request_metrics) : !can(regex("^[A-Za-z0-9._-]{1,64}$", name))])
    error_message = "request_metrics must have names with up to 64 letters, digits, dots, hyphens and underscores."
  }
}

variable "tags" {
  description = "Tags of the bucket."
  type        = map(string)
  default     = {}
  nullable    = false
}
