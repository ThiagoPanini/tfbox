variable "domain_name" {
  description = <<-EOT
    First domain of the certificate, in lowercase and without a period at the end, such as `example.com` or `*.example.com`. It has up to 64 characters: put a longer one in `subject_alternative_names`.

    A wildcard covers one level of names, and not the domain itself: `*.example.com` covers `www.example.com`, but neither `example.com` nor `api.www.example.com`.

    A change in any name of the certificate creates another one. The plan has to know the names, so they cannot come from a resource that does not exist yet.
  EOT
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^(\\*\\.)?([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z0-9][a-z0-9-]{0,61}[a-z0-9]$", var.domain_name)) && length(var.domain_name) <= 64
    error_message = "domain_name must be a full domain name in lowercase, such as \"example.com\" or \"*.example.com\", without a period at the end and with up to 64 characters. Put a longer one in subject_alternative_names."
  }
}

variable "subject_alternative_names" {
  description = "Other domains of the certificate, in the same format as `domain_name` and with up to 253 characters each. AWS starts with a limit of 10 names in a certificate, counting `domain_name`, and raises it up to 100 when asked. Above the limit of the account, the provider repeats the request and the apply seems to hang. Defaults to none."
  type        = set(string)
  default     = []
  nullable    = false

  validation {
    condition = alltrue([
      for name in var.subject_alternative_names :
      can(regex("^(\\*\\.)?([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z0-9][a-z0-9-]{0,61}[a-z0-9]$", name)) && length(name) <= 253
    ])
    error_message = "subject_alternative_names must have full domain names in lowercase, such as \"www.example.com\" or \"*.example.com\", without a period at the end and with up to 253 characters."
  }

  validation {
    condition     = length(setunion([var.domain_name], var.subject_alternative_names)) <= 100
    error_message = "subject_alternative_names and domain_name can have up to 100 names together."
  }
}

variable "zone_ids" {
  description = <<-EOT
    Public Route 53 zones that answer for the domains of the certificate, where the module writes the validation records. The key is the domain of the zone and the value is its ID, such as `{ "example.com" = module.zone.zone_id }`. Every domain needs a zone, and with more than one it goes to the closest: with `example.com` and `app.example.com`, `api.app.example.com` goes to the second.

    Use `{}` when the domain is in another DNS service. The module then writes no record and waits just the same, so another provider has to write the ones of `validation_records` in the same apply. By hand, copy them from the ACM console while the apply waits, because outputs only show at its end.
  EOT
  type        = map(string)
  nullable    = false

  validation {
    condition = length(var.zone_ids) == 0 || alltrue([
      for name in setunion([var.domain_name], var.subject_alternative_names) : anytrue([
        for zone in keys(var.zone_ids) : trimprefix(name, "*.") == zone || endswith(name, ".${zone}")
      ])
    ])
    error_message = "zone_ids must have the zone of every name of the certificate: its key is the domain of the zone, and the name is that domain or ends with it."
  }
}

variable "region" {
  description = "Region of the certificate, which has to be the one of whatever uses it, and `us-east-1` for CloudFront. The plan does not catch a wrong one. Defaults to null, which is the region of the provider."
  type        = string
  default     = null
}

variable "key_algorithm" {
  description = "Algorithm of the key: `RSA_2048`, which every client and AWS service accepts, or `EC_secp384r1`, a shorter key that old clients do not accept. Defaults to `RSA_2048`. A change creates another certificate. `EC_prime256v1` is refused because, from 2027-03-15, Chrome no longer accepts the chain that AWS signs it with."
  type        = string
  default     = "RSA_2048"
  nullable    = false

  validation {
    condition     = contains(["RSA_2048", "EC_secp384r1"], var.key_algorithm)
    error_message = "key_algorithm must be \"RSA_2048\" or \"EC_secp384r1\". Chrome stops accepting the chain of \"EC_prime256v1\" on 2027-03-15."
  }
}

variable "issuance_timeout" {
  description = "How long the apply waits for AWS to issue the certificate, such as `45m` or `1h`. It usually takes about a minute, and AWS says that it can take 30. Defaults to `30m`. When the time is over, the apply fails and the next one takes up the wait. AWS gives up after 72 hours."
  type        = string
  default     = "30m"
  nullable    = false
}

variable "tags" {
  description = "Tags of the certificate."
  type        = map(string)
  default     = {}
  nullable    = false
}
