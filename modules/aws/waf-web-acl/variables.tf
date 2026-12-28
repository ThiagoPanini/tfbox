variable "name" {
  description = "Name of the web ACL and of its metric. The lists of addresses and the log group take it too."
  type        = string
  nullable    = false
}

variable "scope" {
  description = "`CLOUDFRONT`, for a distribution, or `REGIONAL`, for a load balancer or a REST API. With `CLOUDFRONT`, everything is created in us-east-1."
  type        = string
  nullable    = false
}

variable "mode" {
  description = "`block`, or `count` to only observe: nothing is blocked or challenged, and the log tells what would be. A rule that allows still does."
  type        = string
  default     = "block"
  nullable    = false
}

variable "default_action" {
  description = "What to do with a request that no rule decided on: `allow`, or `block` to make the web ACL an allow list."
  type        = string
  default     = "allow"
  nullable    = false
}

variable "managed_rule_groups" {
  description = <<-EOT
    Groups of rules of AWS and of others, by name. It adds to the three that are on by default: `ip_reputation`, `common` and `bad_inputs`. The other short names are `anti_ddos`, `anonymous_ip`, `sql`, `linux`, `unix`, `windows`, `php`, `wordpress`, `admin` and `bot_control`. A key of your own takes `name`.

    - `enabled`: set to false to turn off one of the three.
    - `count_only`: set to true for this group alone to count, without blocking.
    - `rule_actions`: action of a rule of the group, by its name: `allow`, `block`, `captcha`, `challenge` or `count`.
    - `when`, `unless`: the group only reads the requests that match, with the keys of `rules`.
    - `version`: fixed version of the group, such as `Version_2.7`. Without it, the one that AWS takes as default.
    - `name`, `vendor_name`: name and vendor of a group without a short name.
    - `config`: JSON of an item of `ManagedRuleGroupConfigs`, for a group that asks for one. `anti_ddos` and `bot_control` have one of the module without it.
  EOT
  type = map(object({
    enabled      = optional(bool, true)
    count_only   = optional(bool, false)
    name         = optional(string)
    vendor_name  = optional(string, "AWS")
    version      = optional(string)
    rule_actions = optional(map(string), {})
    when         = optional(map(list(string)), {})
    unless       = optional(map(list(string)), {})
    config       = optional(string)
  }))
  default  = {}
  nullable = false
}

variable "exceptions" {
  description = <<-EOT
    Rules of the groups of AWS that do not block where a condition matches, by a name of yours.

    - `rules`: names of the rules, such as `SizeRestrictions_BODY`.
    - `when`: conditions of the requests that the rules let through, with the keys of `rules`.
  EOT
  type = map(object({
    rules = list(string)
    when  = map(list(string))
  }))
  default  = {}
  nullable = false
}

variable "rate_limits" {
  description = <<-EOT
    Limits of requests from one IP address, by name. The key `default` is the limit of the whole site, which is already on; the others add to it.

    - `enabled`: set to false to turn the limit off.
    - `requests`: requests that one address can send in the window before the action applies.
    - `window_seconds`: window that the requests are counted in: 60, 120, 300 or 600.
    - `when`, `unless`: only the requests that match are counted and limited, with the keys of `rules`.
    - `action`: `block`, `count`, `captcha` or `challenge`.
    - `response`: what a `block` answers, in the place of 403, as in `rules`.
  EOT
  type = map(object({
    enabled        = optional(bool, true)
    requests       = optional(number, 2000)
    window_seconds = optional(number, 300)
    when           = optional(map(list(string)), {})
    unless         = optional(map(list(string)), {})
    action         = optional(string, "block")
    response = optional(object({
      status_code  = number
      body         = optional(string)
      content_type = optional(string, "TEXT_PLAIN")
    }))
  }))
  default  = {}
  nullable = false
}

variable "rules" {
  description = <<-EOT
    Rules of your own, applied in the order of the list, before the groups of AWS.

    - `name`: name of the rule and of its metric.
    - `action`: `allow`, `block`, `count`, `captcha` or `challenge`.
    - `when`, `unless`: the conditions of the requests that the rule is for, and of the ones that it leaves out. Every key has to match, each one with any of its values. The keys are `paths`, `methods`, `hosts`, `header:<name>`, `ips`, `ip_set_arns`, `countries`, `asns` and `labels`. A `*` at the start or the end of a value of `paths`, `hosts` or `header:<name>` stands for any text.
    - `statement`: JSON of a `Statement` of AWS WAF, in the place of `when` and `unless`.
    - `after_managed_rules`: set to true to apply the rule after the groups.
    - `response`: what a `block` answers, in the place of 403: `status_code`, `body` and `content_type`, which is `TEXT_PLAIN`, `TEXT_HTML` or `APPLICATION_JSON`.
    - `request_headers`: headers that the request takes on its way, which arrive as `x-amzn-waf-<name>`.
    - `adds_labels`: labels that the rule adds, which another rule can read.
  EOT
  type = list(object({
    name                = string
    action              = string
    when                = optional(map(list(string)), {})
    unless              = optional(map(list(string)), {})
    statement           = optional(string)
    after_managed_rules = optional(bool, false)
    response = optional(object({
      status_code  = number
      body         = optional(string)
      content_type = optional(string, "TEXT_PLAIN")
    }))
    request_headers = optional(map(string), {})
    adds_labels     = optional(list(string), [])
  }))
  default  = []
  nullable = false
}

variable "client_ip_header" {
  description = "Header with the address of whoever sent the request, behind another proxy. The limits, the countries, the networks and the lists of addresses look at it, in the place of the address of the connection."
  type        = string
  default     = null
}

variable "body_inspection_kb" {
  description = "How much of the body of a request AWS WAF reads, in KB: 16, 32, 48 or 64. Without it, 16, or 8 for a load balancer, which the option does not reach. It does not reach an App Runner service either, because AWS WAF refuses the setting for it in a region without App Runner."
  type        = number
  default     = null
}

variable "tokens" {
  description = <<-EOT
    Where and for how long a solved challenge is good.

    - `domains`: domains that the token of a challenge is good for, besides the one of the protected resource.
    - `captcha_seconds`: how long a solved `captcha` is good.
    - `challenge_seconds`: how long a solved `challenge` is good.
  EOT
  type = object({
    domains           = optional(set(string), [])
    captcha_seconds   = optional(number, 300)
    challenge_seconds = optional(number, 300)
  })
  default  = {}
  nullable = false
}

variable "logs" {
  description = <<-EOT
    Log of the requests in CloudWatch Logs, in the log group `aws-waf-logs-<name>`, which the module creates.

    - `enabled`: set to false for no log.
    - `retention_in_days`: how long the log group keeps a record.
    - `kms_key_arn`: KMS key that encrypts the log group, instead of the one of CloudWatch Logs.
    - `all_requests`: set to true to log every request. Without it, only what was blocked, counted or challenged is logged.
  EOT
  type = object({
    enabled           = optional(bool, true)
    retention_in_days = optional(number, 30)
    kms_key_arn       = optional(string)
    all_requests      = optional(bool, false)
  })
  default  = {}
  nullable = false
}

variable "data_protection" {
  description = <<-EOT
    What the log and the sampled requests hide, in the place of the value.

    - `enabled`: set to false to hide nothing.
    - `headers`: names of the headers to hide.
    - `query_string`: whether to hide the query string.
  EOT
  type = object({
    enabled      = optional(bool, true)
    headers      = optional(set(string), ["authorization", "cookie"])
    query_string = optional(bool, true)
  })
  default  = {}
  nullable = false
}

variable "tags" {
  description = "Tags of the web ACL, the lists of addresses and the log group."
  type        = map(string)
  default     = {}
  nullable    = false
}
