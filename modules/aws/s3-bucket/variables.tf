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

variable "tags" {
  description = "Tags of the bucket."
  type        = map(string)
  default     = {}
  nullable    = false
}
