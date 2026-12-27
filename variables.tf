variable "name" {
  description = "Domain or subdomain of the zone, such as `example.com`, in lowercase and without the trailing dot. Write a name with accents in punycode. Changing it would create another zone, which Terraform refuses."
  type        = string
  nullable    = false

  validation {
    condition     = length(var.name) <= 255 && can(regex("^([a-z0-9_]([a-z0-9_-]{0,61}[a-z0-9_])?\\.)+[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?$", var.name))
    error_message = "name must be a domain or subdomain of two labels or more, such as \"example.com\", in lowercase, without the trailing dot and of at most 255 characters. Each label takes up to 63 letters, digits, hyphens and, except the last one, underscores, and no hyphen at its start or end. Write a name with accents in punycode."
  }
}

variable "comment" {
  description = "Comment of the zone, of up to 256 characters."
  type        = string
  default     = "Managed by Terraform"
  nullable    = false
}

variable "records" {
  description = <<-EOT
    Records of the domain. The key is yours and only identifies the item: renaming it deletes the record and creates it again, unless you add a `moved` block.

    - `name`: full name of the record, such as `www.example.com`, or the name of the zone for its root. `@` and names relative to the zone are not taken. A wildcard starts with `*.`. Write a name with accents in punycode.
    - `type`: record type, such as `A`, `AAAA`, `CNAME`, `MX`, `TXT`, `CAA` or `NS`. All the values of one name and type go in one item. A `CNAME` cannot be at the root of the zone, where an alias of type `A` does its job, nor share its name with another type. The `NS` and `SOA` records of the root belong to AWS.
    - `ttl`: seconds that resolvers keep the answer, 300 by default. An alias takes none.
    - `values`: values of the record, as Route 53 writes them, such as `10 mail.example.com` for MX and `0 issue "amazon.com"` for CAA. An `A` item takes IPv4 addresses, an `AAAA` item IPv6 ones, and a `CNAME` item a single name. Write each TXT value without quotes, in one piece and of at most 4000 characters: the module splits it into strings of 255 characters and quotes them. A line break in a TXT value is lost: the value is split there too, and whoever reads the record joins the two sides with nothing in between. Give either `values` or `alias`.
    - `alias`: AWS resource that the record points at, in place of `values`. `dns_name` and `zone_id` take the outputs of the same names of the `load-balancer` module, and an `A` record is enough for it, which only has IPv4 addresses. `evaluate_target_health` is false by default, and has to stay false for a CloudFront distribution. Terraform may create an alias before the item of `records` that it points at: to send `www` to the root, use a `CNAME` record.
  EOT
  type = map(object({
    name   = string
    type   = string
    ttl    = optional(number)
    values = optional(list(string))
    alias = optional(object({
      dns_name               = string
      zone_id                = string
      evaluate_target_health = optional(bool, false)
    }))
  }))
  default  = {}
  nullable = false

  # The checks of records ask whether some item breaks them, with anytrue, and not whether all items
  # pass, with alltrue: alltrue answers nothing once it meets a value that is only known at the
  # apply, and the mistakes of the items after it would only stop the apply.
  validation {
    condition     = !anytrue([for r in var.records : (r.values != null) == (r.alias != null)])
    error_message = "records[*] must have either values or alias: values for what the record answers, or alias to point it at an AWS resource."
  }

  # type and the attributes of alias are required, and Terraform takes a null in them, from an output
  # or a variable without a value.
  validation {
    condition     = !anytrue([for r in var.records : r.type == null])
    error_message = "records[*].type must not be null: give the type of the record, such as A, CNAME or TXT."
  }

  validation {
    condition     = !anytrue([for r in var.records : r.alias == null ? false : r.alias.dns_name == null])
    error_message = "records[*].alias.dns_name must not be null: give the DNS name of the resource that the alias points at, such as the output dns_name of the load-balancer module."
  }

  validation {
    condition     = !anytrue([for r in var.records : r.alias == null ? false : r.alias.zone_id == null])
    error_message = "records[*].alias.zone_id must not be null: give the hosted zone ID of the resource that the alias points at, such as the output zone_id of the load-balancer module."
  }

  validation {
    condition     = !anytrue([for r in var.records : r.alias != null && r.ttl != null])
    error_message = "records[*].ttl must be left out with records[*].alias, because an alias takes the TTL of the resource that it points at."
  }

  validation {
    condition     = !anytrue([for r in var.records : try(r.ttl < 0 || r.ttl > 2147483647 || floor(r.ttl) != r.ttl, false)])
    error_message = "records[*].ttl must be a whole number of seconds from 0 to 2147483647, or be left out for 300."
  }

  # The provider takes a name of another domain, and adds the zone to the end of it.
  validation {
    condition = !anytrue([
      for r in var.records :
      try(lower(trimsuffix(r.name, ".")) != var.name && !endswith(lower(trimsuffix(r.name, ".")), ".${var.name}"), false)
    ])
    error_message = "records[*].name must be the full name of a record of the zone: ${var.name} for its root, or a name that ends with .${var.name}. Neither @ nor a name relative to the zone, such as www, is taken."
  }

  # @ is left to the check above, whose message says what to write for the root.
  validation {
    condition = !anytrue([
      for r in var.records :
      r.name != "@" && (!can(regex("^(\\*\\.)?([A-Za-z0-9_-]{1,63}\\.)*[A-Za-z0-9_-]{1,63}\\.?$", r.name)) || r.type == "NS" && startswith(r.name, "*"))
    ])
    error_message = "records[*].name must have labels of up to 63 letters, digits, hyphens and underscores, separated by dots. A * is only taken as the whole first label, and not in an NS item. Write a name with accents in punycode."
  }

  # The provider ignores the case and the trailing dot of a name. Each pair of items is compared on
  # its own: distinct() answers nothing about the whole list with a single unknown name in it.
  validation {
    condition = !anytrue([
      for key, r in var.records : anytrue([
        for other_key, other in var.records :
        try(key != other_key && r.type == other.type && lower(trimsuffix(r.name, ".")) == lower(trimsuffix(other.name, ".")), false)
      ])
    ])
    error_message = "records[*].name and records[*].type must not be the same in two items, whatever the case and the trailing dot of the name: put all the values of one name and type in the values of a single item."
  }

  validation {
    condition     = !anytrue([for r in var.records : try(r.type == "CNAME" && lower(trimsuffix(r.name, ".")) == var.name, false)])
    error_message = "records[*].type must not be CNAME at the root of the zone, ${var.name}, where DNS takes none. To point the root at an AWS resource, use alias with type A."
  }

  validation {
    condition = !anytrue([
      for cname in var.records : cname.type == "CNAME" && anytrue([
        for r in var.records : try(r.type != "CNAME" && lower(trimsuffix(r.name, ".")) == lower(trimsuffix(cname.name, ".")), false)
      ])
    ])
    error_message = "records[*].type must not be CNAME on a name that has an item of another type, because DNS takes no other record beside a CNAME."
  }

  validation {
    condition     = !anytrue([for r in var.records : r.type == "CNAME" && try(length(r.values) > 1, false)])
    error_message = "records[*].values of a CNAME item must have a single value: the one name that it points at."
  }

  validation {
    condition     = !anytrue([for r in var.records : try(contains(["NS", "SOA"], r.type) && lower(trimsuffix(r.name, ".")) == var.name, false)])
    error_message = "records[*].type must not be NS or SOA at the root of the zone, ${var.name}: AWS creates those two records with the zone. Only a name below the root takes an NS item, which delegates it."
  }

  validation {
    condition     = !anytrue([for r in var.records : try(length(r.values) == 0 || anytrue([for value in r.values : value == null]), false)])
    error_message = "records[*].values must have one value or more, and none of them null."
  }

  validation {
    condition     = !anytrue([for r in var.records : r.type == "TXT" && try(anytrue([for value in r.values : strcontains(value, "\"") || length(value) > 4000]), false)])
    error_message = "records[*].values of a TXT item must have no quotes and at most 4000 characters each. Write each text as it is, in one piece: the module splits it into strings of 255 characters and puts the quotes."
  }

  validation {
    condition     = !anytrue([for r in var.records : r.type == "A" && try(anytrue([for value in r.values : !can(cidrnetmask("${value}/32"))]), false)])
    error_message = "records[*].values of an A item must be IPv4 addresses, such as 192.0.2.10. An IPv6 address goes in an AAAA item, and an AWS resource in alias."
  }

  validation {
    condition     = !anytrue([for r in var.records : r.type == "AAAA" && try(anytrue([for value in r.values : !can(cidrhost("${value}/128", 0))]), false)])
    error_message = "records[*].values of an AAAA item must be IPv6 addresses, such as 2001:db8::1. An IPv4 address goes in an A item."
  }

  # Z2FDTNDATAQYW2 is the zone of every CloudFront distribution.
  validation {
    condition     = !anytrue([for r in var.records : try(r.alias.zone_id == "Z2FDTNDATAQYW2" && r.alias.evaluate_target_health, false)])
    error_message = "records[*].alias.evaluate_target_health must be false, or left out, for an alias to a CloudFront distribution, whose health Route 53 cannot evaluate."
  }
}

variable "query_log" {
  description = <<-EOT
    Log of the DNS queries that the zone receives, in CloudWatch Logs, or null to keep none. The module creates the log group `/aws/route53/<name>` in us-east-1, the only region that Route 53 writes to, and the permission for Route 53 to write to it. No provider of us-east-1 is needed.

    - `retention_in_days`: days CloudWatch keeps the log, 30 by default. It takes 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288 or 3653 days, and 0 keeps the log forever.
    - `kms_key_arn`: ARN of a KMS key of yours in us-east-1, and not of an alias, that encrypts the log group, or null, the default, to leave it to the encryption of CloudWatch Logs. The policy of the key has to let CloudWatch Logs of us-east-1, the principal `logs.us-east-1.amazonaws.com`, use it.
  EOT
  type = object({
    retention_in_days = optional(number, 30)
    kms_key_arn       = optional(string)
  })
  default = null

  validation {
    condition = var.query_log == null ? true : contains(
      [0, 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653],
      var.query_log.retention_in_days
    )
    error_message = "query_log.retention_in_days must be 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288 or 3653, or 0 to keep the log forever."
  }

  # The log group only takes a key of its own region.
  validation {
    condition     = var.query_log == null ? true : var.query_log.kms_key_arn == null ? true : can(regex("^arn:aws:kms:us-east-1:[0-9]{12}:key/.+$", var.query_log.kms_key_arn))
    error_message = "query_log.kms_key_arn must be the ARN of a KMS key of us-east-1, where the log group is, and not of an alias, such as \"arn:aws:kms:us-east-1:123456789012:key/1234abcd-12ab-34cd-56ef-1234567890ab\", or null."
  }
}

variable "accelerated_recovery" {
  description = "Turns on accelerated recovery, which lets the records of the zone be changed while us-east-1, where Route 53 takes the changes, is out. It cannot be used with a CloudFront flat-rate pricing plan. Turning it on can take hours, more than the 30 minutes that the provider waits. Turn it on in a zone that already exists: if the wait runs out while the zone is being created, Terraform marks it to be replaced, and then refuses every plan until you clear the mark with `terraform untaint`."
  type        = bool
  default     = false
  nullable    = false
}

variable "delegation_set_id" {
  description = "ID of a reusable delegation set of yours, without the `/delegationset/` prefix, such as the `id` of an `aws_route53_delegation_set`, or null for name servers that AWS picks. The zone takes the four name servers of the set, so that a zone created again in it keeps them. It can only be chosen when the zone is created: changing it would create another zone, which Terraform refuses. A zone and the zone of one of its subdomains cannot use the same delegation set."
  type        = string
  default     = null

  # The provider reads the ID back without the prefix, and every later plan would ask to create the
  # zone again.
  validation {
    condition     = var.delegation_set_id == null ? true : !startswith(var.delegation_set_id, "/delegationset/")
    error_message = "delegation_set_id must be the ID of the delegation set alone, such as \"N1PA6795SAM86S\": leave out the /delegationset/ prefix."
  }
}

variable "force_destroy" {
  description = "Lets Terraform delete a zone that still has records, which AWS refuses, by deleting them first, including the records that other configurations created in it. It only takes effect once applied: turn it on, apply, and only then remove the `module` block. It does not lift the refusal of Terraform to destroy the zone."
  type        = bool
  default     = false
  nullable    = false
}

variable "tags" {
  description = "Tags of the zone and of the log group of the queries. AWS takes at most 10 tags on a zone, counting the `default_tags` of the provider."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = length(var.tags) <= 10
    error_message = "tags must have at most 10 entries, which is what AWS takes on a zone, where the default_tags of the provider count too."
  }
}
