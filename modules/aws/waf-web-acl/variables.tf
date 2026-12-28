locals {
  # The names that the caller writes: of the web ACL, of a rule, and the keys of the maps. With up to 50 characters, the
  # name of each list of addresses fits in the 128 that AWS takes.
  name_pattern = "^[0-9A-Za-z_-]{1,50}$"

  # Every type of Statement that AWS has.
  statement_types = [
    "AndStatement", "AsnMatchStatement", "ByteMatchStatement", "GeoMatchStatement", "IPSetReferenceStatement",
    "LabelMatchStatement", "ManagedRuleGroupStatement", "NotStatement", "OrStatement", "RateBasedStatement",
    "RegexMatchStatement", "RegexPatternSetReferenceStatement", "RuleGroupReferenceStatement", "SizeConstraintStatement",
    "SqliMatchStatement", "XssMatchStatement",
  ]

  # The keys of when and unless, and what a value of each one looks like. Each variable with conditions has the same
  # validations of them, because a module cannot write a function to share.
  # A * stands for any text, only at the start or the end of a value, and AWS compares up to 200 characters.
  condition_keys = "^(paths|methods|hosts|ips|ip_set_arns|countries|asns|labels|header:[^: ]{1,64})$"
  condition_values = {
    paths   = "^(/|\\*[^*?])[^*?]{0,199}\\*?$"
    methods = "^[^a-z*]{1,200}$"
    hosts   = "^\\*?[^*]{1,200}\\*?$"
    header  = "^\\*?[^*]{1,200}\\*?$"
    ips     = "^[^/]+(/0*[1-9][0-9]*)?$"
    # A web ACL of CloudFront only reads the lists of CloudFront, which are in us-east-1.
    ip_set_arns = "^arn:aws[a-z-]*:wafv2:${var.scope == "CLOUDFRONT" ? "us-east-1:[0-9]{12}:global" : "[a-z0-9-]+:[0-9]{12}:regional"}/ipset/[^/]+/[^/]+$"
    countries   = "^[A-Z]{2}$"
    asns        = "^[0-9]{1,10}$"
    labels      = "^[0-9A-Za-z_:-]+$"
  }

  condition_keys_help    = "paths, methods, hosts, header:<name>, with a name of up to 64 characters, ips, ip_set_arns, countries, asns and labels"
  condition_values_help  = "Each key has at least one value. paths start with / or * and have no ?. In paths, hosts and header:<name>, a * goes only at the start or the end of a value, never alone, and the rest has up to 200 characters. methods are in uppercase, such as POST. ips are never /0. ip_set_arns are ARNs of IP sets of the same scope. countries are two uppercase letters, such as BR, and GB for the United Kingdom. asns are numbers, such as 64496. labels have only letters, digits, _, - and :."
  condition_numbers_help = "ips takes IPv4 and IPv6 addresses and CIDR blocks, such as 198.51.100.7 or 2001:db8::/48, and asns up to 100 numbers from 0 to 4294967295."
}

variable "name" {
  description = "Name of the web ACL and of its metric. The lists of addresses and the log group take it too."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex(local.name_pattern, var.name)) && !contains(["All", "Default_Action"], var.name)
    error_message = "name must have from 1 to 50 letters, digits, _ and -, and not be All or Default_Action, which AWS keeps."
  }
}

variable "scope" {
  description = "`CLOUDFRONT`, for a distribution, or `REGIONAL`, for a load balancer or a REST API. With `CLOUDFRONT`, everything is created in us-east-1."
  type        = string
  nullable    = false

  validation {
    condition     = contains(["CLOUDFRONT", "REGIONAL"], var.scope)
    error_message = "scope must be \"CLOUDFRONT\" or \"REGIONAL\"."
  }
}

variable "mode" {
  description = "`block`, or `count` to only observe: nothing is blocked or challenged, and the log tells what would be. A rule that allows still does."
  type        = string
  default     = "block"
  nullable    = false

  validation {
    condition     = contains(["block", "count"], var.mode)
    error_message = "mode must be \"block\" or \"count\"."
  }
}

variable "default_action" {
  description = "What to do with a request that no rule decided on: `allow`, or `block` to make the web ACL an allow list."
  type        = string
  default     = "allow"
  nullable    = false

  validation {
    condition     = contains(["allow", "block"], var.default_action)
    error_message = "default_action must be \"allow\" or \"block\"."
  }

  validation {
    condition     = var.default_action != "block" || var.mode != "count"
    error_message = "default_action must be \"allow\" when mode is \"count\", which blocks nothing."
  }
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

  validation {
    condition     = alltrue([for key in keys(var.managed_rule_groups) : can(regex(local.name_pattern, key)) && !endswith(key, "-unless")])
    error_message = "Each key of managed_rule_groups must have from 1 to 50 letters, digits, _ and -, and not end in -unless, which is how the name of a list of addresses ends."
  }

  validation {
    condition     = alltrue([for key, group in var.managed_rule_groups : contains(keys(local.known_groups), key) || try(length(group.name) > 0, false)])
    error_message = "managed_rule_groups takes the keys ${join(", ", keys(local.known_groups))}, or a key of yours with the name of the group in name."
  }

  validation {
    condition     = alltrue([for key, group in var.managed_rule_groups : !contains(keys(local.known_groups), key) || (group.name == null && group.vendor_name == "AWS")])
    error_message = "managed_rule_groups must not set name or vendor_name under ${join(", ", keys(local.known_groups))}, which are groups of AWS: use a key of yours."
  }

  validation {
    condition     = alltrue(flatten([for group in var.managed_rule_groups : [for action in values(group.rule_actions) : contains(["allow", "block", "captcha", "challenge", "count"], action)]]))
    error_message = "managed_rule_groups[*].rule_actions must give each rule allow, block, captcha, challenge or count."
  }

  validation {
    condition     = alltrue([for group in var.managed_rule_groups : group.version == null ? true : can(regex("^[0-9A-Za-z_#:./-]{1,64}$", group.version))])
    error_message = "managed_rule_groups[*].version must be the name of a version of the group, such as Version_2.7, or null."
  }

  validation {
    condition     = alltrue([for group in var.managed_rule_groups : group.config == null ? true : can(keys(jsondecode(group.config)))])
    error_message = "managed_rule_groups[*].config must be the JSON of one item of ManagedRuleGroupConfigs, an object, such as jsonencode({ AWSManagedRulesBotControlRuleSet = { InspectionLevel = \"TARGETED\" } })."
  }

  validation {
    condition     = alltrue([for key in flatten([for block in flatten([for group in var.managed_rule_groups : [group.when, group.unless]]) : keys(block)]) : can(regex(local.condition_keys, key))])
    error_message = "managed_rule_groups[*].when and managed_rule_groups[*].unless can only have the keys ${local.condition_keys_help}."
  }

  validation {
    condition = alltrue(flatten([for block in flatten([for group in var.managed_rule_groups : [group.when, group.unless]]) : [
      for key, values in block : [for value in coalescelist(values, [""]) : can(regex(lookup(local.condition_values, split(":", key)[0], ""), value))]
    ]]))
    error_message = "managed_rule_groups[*].when and managed_rule_groups[*].unless have a value that AWS WAF does not take. ${local.condition_values_help}"
  }

  validation {
    condition = alltrue(flatten([for block in flatten([for group in var.managed_rule_groups : [group.when, group.unless]]) : [for key, values in block : try(
      key == "ips" ? [for ip in values : can(cidrhost(strcontains(ip, "/") ? ip : "${ip}/${strcontains(ip, ":") ? 128 : 32}", 0))] :
      key == "asns" ? concat([length(values) <= 100], [for asn in values : try(tonumber(asn) <= 4294967295, true)]) : [],
    [])]]))
    error_message = "managed_rule_groups[*].when and managed_rule_groups[*].unless: ${local.condition_numbers_help}"
  }

  validation {
    condition     = alltrue([for label in flatten([for key, group in var.managed_rule_groups : [try(group.when.labels, []), try(group.unless.labels, [])] if key != "bot_control" && group.name == null]) : !can(regex("^awswaf:managed:", label))])
    error_message = "managed_rule_groups[*].when and managed_rule_groups[*].unless can only read a label of awswaf:managed: in bot_control and in a group with name, which run after the groups that add it."
  }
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

  validation {
    condition     = alltrue([for key in keys(var.exceptions) : can(regex(local.name_pattern, key)) && !endswith(key, "-unless")])
    error_message = "Each key of exceptions must have from 1 to 50 letters, digits, _ and -, and not end in -unless, which is how the name of a list of addresses ends."
  }

  validation {
    condition     = alltrue([for exception in var.exceptions : try(length(exception.rules) > 0 && length(exception.when) > 0, false)])
    error_message = "exceptions[*] must have the names of the rules in rules and at least one condition in when: without one, turn the rule off with rule_actions."
  }

  validation {
    condition     = alltrue([for key in flatten([for block in [for exception in var.exceptions : exception.when if exception.when != null] : keys(block)]) : can(regex(local.condition_keys, key))])
    error_message = "exceptions[*].when can only have the keys ${local.condition_keys_help}."
  }

  validation {
    condition = alltrue(flatten([for block in [for exception in var.exceptions : exception.when if exception.when != null] : [
      for key, values in block : [for value in coalescelist(values, [""]) : can(regex(lookup(local.condition_values, split(":", key)[0], ""), value))]
    ]]))
    error_message = "exceptions[*].when has a value that AWS WAF does not take. ${local.condition_values_help}"
  }

  validation {
    condition = alltrue(flatten([for block in [for exception in var.exceptions : exception.when if exception.when != null] : [for key, values in block : try(
      key == "ips" ? [for ip in values : can(cidrhost(strcontains(ip, "/") ? ip : "${ip}/${strcontains(ip, ":") ? 128 : 32}", 0))] :
      key == "asns" ? concat([length(values) <= 100], [for asn in values : try(tonumber(asn) <= 4294967295, true)]) : [],
    [])]]))
    error_message = "exceptions[*].when: ${local.condition_numbers_help}"
  }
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

  validation {
    condition     = alltrue([for key in keys(var.rate_limits) : can(regex(local.name_pattern, key)) && !endswith(key, "-unless")])
    error_message = "Each key of rate_limits must have from 1 to 50 letters, digits, _ and -, and not end in -unless, which is how the name of a list of addresses ends."
  }

  validation {
    condition     = length([for limit in merge({ default = { enabled = true } }, var.rate_limits) : limit if limit.enabled]) <= 10
    error_message = "rate_limits must leave at most 10 limits on, the most that AWS takes, counting default, which is on unless it has enabled = false."
  }

  validation {
    condition     = alltrue([for limit in var.rate_limits : limit.requests >= 10 && limit.requests <= 2000000000 && floor(limit.requests) == limit.requests])
    error_message = "rate_limits[*].requests must be a whole number from 10 to 2000000000."
  }

  validation {
    condition     = alltrue([for limit in var.rate_limits : contains([60, 120, 300, 600], limit.window_seconds)])
    error_message = "rate_limits[*].window_seconds must be 60, 120, 300 or 600."
  }

  validation {
    condition     = alltrue([for limit in var.rate_limits : contains(["block", "count", "captcha", "challenge"], limit.action)])
    error_message = "rate_limits[*].action must be \"block\", \"count\", \"captcha\" or \"challenge\". A limit cannot allow."
  }

  validation {
    condition     = alltrue([for limit in var.rate_limits : limit.response == null || limit.action == "block"])
    error_message = "rate_limits[*].response only goes with action = \"block\"."
  }

  validation {
    condition     = alltrue([for limit in var.rate_limits : limit.response == null ? true : contains(range(200, 600), limit.response.status_code)])
    error_message = "rate_limits[*].response.status_code must be a status from 200 to 599."
  }

  validation {
    condition     = alltrue([for limit in var.rate_limits : try(length(limit.response.body) >= 1 && length(limit.response.body) <= 4096, true)])
    error_message = "rate_limits[*].response.body must have from 1 to 4096 characters, or be left out."
  }

  validation {
    condition     = alltrue([for limit in var.rate_limits : try(contains(["TEXT_PLAIN", "TEXT_HTML", "APPLICATION_JSON"], limit.response.content_type), true)])
    error_message = "rate_limits[*].response.content_type must be \"TEXT_PLAIN\", \"TEXT_HTML\" or \"APPLICATION_JSON\"."
  }

  validation {
    condition     = alltrue([for key in flatten([for block in flatten([for limit in var.rate_limits : [limit.when, limit.unless]]) : keys(block)]) : can(regex(local.condition_keys, key))])
    error_message = "rate_limits[*].when and rate_limits[*].unless can only have the keys ${local.condition_keys_help}."
  }

  validation {
    condition = alltrue(flatten([for block in flatten([for limit in var.rate_limits : [limit.when, limit.unless]]) : [
      for key, values in block : [for value in coalescelist(values, [""]) : can(regex(lookup(local.condition_values, split(":", key)[0], ""), value))]
    ]]))
    error_message = "rate_limits[*].when and rate_limits[*].unless have a value that AWS WAF does not take. ${local.condition_values_help}"
  }

  validation {
    condition = alltrue(flatten([for block in flatten([for limit in var.rate_limits : [limit.when, limit.unless]]) : [for key, values in block : try(
      key == "ips" ? [for ip in values : can(cidrhost(strcontains(ip, "/") ? ip : "${ip}/${strcontains(ip, ":") ? 128 : 32}", 0))] :
      key == "asns" ? concat([length(values) <= 100], [for asn in values : try(tonumber(asn) <= 4294967295, true)]) : [],
    [])]]))
    error_message = "rate_limits[*].when and rate_limits[*].unless: ${local.condition_numbers_help}"
  }

  validation {
    condition     = alltrue([for label in flatten([for limit in var.rate_limits : [try(limit.when.labels, []), try(limit.unless.labels, [])]]) : !can(regex("^awswaf:managed:", label))])
    error_message = "rate_limits[*].when and rate_limits[*].unless cannot read a label of awswaf:managed:, which does not exist yet: the limits run before the groups. Use a rule of rules with after_managed_rules = true."
  }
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

  validation {
    condition     = alltrue([for rule in var.rules : can(regex(local.name_pattern, rule.name))])
    error_message = "rules[*].name must have from 1 to 50 letters, digits, _ and -."
  }

  validation {
    condition     = length(distinct(var.rules[*].name)) == length(var.rules)
    error_message = "rules[*].name must not repeat: each rule has a name of its own."
  }

  validation {
    condition     = alltrue([for rule in var.rules : !can(regex("(?i)^(aws|shield|prefm|postfm|managed-|rate-limit-|exception-)|^(outside-exceptions|all|default_action)$|-unless$", rule.name))])
    error_message = "rules[*].name must not start with aws, shield, prefm, postfm, managed-, rate-limit- or exception-, be outside-exceptions, all or default_action, or end in -unless, in any case: AWS and the module keep these names."
  }

  validation {
    condition     = alltrue([for rule in var.rules : contains(["allow", "block", "captcha", "challenge", "count"], rule.action)])
    error_message = "rules[*].action must be \"allow\", \"block\", \"count\", \"captcha\" or \"challenge\"."
  }

  validation {
    condition     = alltrue([for rule in var.rules : (rule.statement == null) == (length(rule.when) + length(rule.unless) > 0)])
    error_message = "rules[*] must have conditions in when, in unless or in both, or a statement in their place: one of the two, and not both."
  }

  validation {
    condition     = alltrue([for rule in var.rules : rule.statement == null ? true : try(length(keys(jsondecode(rule.statement))) == 1 && contains(local.statement_types, keys(jsondecode(rule.statement))[0]), false)])
    error_message = "rules[*].statement must be the JSON of one Statement of AWS WAF, an object with its type as the only key, such as jsonencode({ SizeConstraintStatement = { ... } })."
  }

  validation {
    condition     = alltrue([for rule in var.rules : !can(jsondecode(rule.statement).ManagedRuleGroupStatement) && !can(jsondecode(rule.statement).RuleGroupReferenceStatement)])
    error_message = "rules[*].statement cannot be a group of rules, which takes no action of its own: turn it on in managed_rule_groups."
  }

  validation {
    condition     = alltrue([for rule in var.rules : !can(regex("\"ByteMatchStatement\"\\s*:\\s*null", rule.statement))])
    error_message = "rules[*].statement must leave a ByteMatchStatement out instead of writing it as null, which crashes the provider."
  }

  validation {
    condition     = alltrue([for rule in var.rules : rule.response == null || rule.action == "block"])
    error_message = "rules[*].response only goes with action = \"block\"."
  }

  validation {
    condition     = alltrue([for rule in var.rules : length(rule.request_headers) == 0 || rule.action != "block"])
    error_message = "rules[*].request_headers does not go with action = \"block\", which sends no request on."
  }

  validation {
    condition     = alltrue([for rule in var.rules : length(rule.request_headers) <= 10])
    error_message = "rules[*].request_headers takes up to 10 headers."
  }

  validation {
    condition     = alltrue(flatten([for rule in var.rules : [for name in keys(rule.request_headers) : can(regex("^[0-9A-Za-z._$-]{1,64}$", name))]]))
    error_message = "rules[*].request_headers must have names of up to 64 letters, digits, ., _, $ and -, such as visitor, which arrives as x-amzn-waf-visitor."
  }

  validation {
    condition     = alltrue(flatten([for rule in var.rules : [for label in rule.adds_labels : can(regex("^([0-9A-Za-z_-]{1,128}:){0,5}[0-9A-Za-z_-]{1,128}$", label)) && !can(regex("(^|:)(awswaf|aws|waf|rulegroup|webacl|regexpatternset|ipset|managed)(:|$)", label))]]))
    error_message = "rules[*].adds_labels takes names of letters, digits, _ and -, in up to six parts separated by :, and no part can be awswaf, aws, waf, rulegroup, webacl, regexpatternset, ipset or managed."
  }

  validation {
    condition     = alltrue([for rule in var.rules : rule.response == null ? true : contains(range(200, 600), rule.response.status_code)])
    error_message = "rules[*].response.status_code must be a status from 200 to 599."
  }

  validation {
    condition     = alltrue([for rule in var.rules : try(length(rule.response.body) >= 1 && length(rule.response.body) <= 4096, true)])
    error_message = "rules[*].response.body must have from 1 to 4096 characters, or be left out."
  }

  validation {
    condition     = alltrue([for rule in var.rules : try(contains(["TEXT_PLAIN", "TEXT_HTML", "APPLICATION_JSON"], rule.response.content_type), true)])
    error_message = "rules[*].response.content_type must be \"TEXT_PLAIN\", \"TEXT_HTML\" or \"APPLICATION_JSON\"."
  }

  validation {
    condition     = alltrue([for key in flatten([for block in concat(var.rules[*].when, var.rules[*].unless) : keys(block)]) : can(regex(local.condition_keys, key))])
    error_message = "rules[*].when and rules[*].unless can only have the keys ${local.condition_keys_help}."
  }

  validation {
    condition = alltrue(flatten([for block in concat(var.rules[*].when, var.rules[*].unless) : [
      for key, values in block : [for value in coalescelist(values, [""]) : can(regex(lookup(local.condition_values, split(":", key)[0], ""), value))]
    ]]))
    error_message = "rules[*].when and rules[*].unless have a value that AWS WAF does not take. ${local.condition_values_help}"
  }

  validation {
    condition = alltrue(flatten([for block in concat(var.rules[*].when, var.rules[*].unless) : [for key, values in block : try(
      key == "ips" ? [for ip in values : can(cidrhost(strcontains(ip, "/") ? ip : "${ip}/${strcontains(ip, ":") ? 128 : 32}", 0))] :
      key == "asns" ? concat([length(values) <= 100], [for asn in values : try(tonumber(asn) <= 4294967295, true)]) : [],
    [])]]))
    error_message = "rules[*].when and rules[*].unless: ${local.condition_numbers_help}"
  }

  validation {
    condition     = alltrue([for label in flatten([for rule in var.rules : [try(rule.when.labels, []), try(rule.unless.labels, [])] if !rule.after_managed_rules]) : !can(regex("^awswaf:managed:", label))])
    error_message = "rules[*].after_managed_rules must be true in a rule that reads a label of awswaf:managed:, which only exists after its group runs."
  }
}

variable "client_ip_header" {
  description = "Header with the address of whoever sent the request, behind another proxy. The limits, the countries, the networks and the lists of addresses look at it, in the place of the address of the connection."
  type        = string
  default     = null

  validation {
    condition     = var.client_ip_header == null ? true : can(regex("^[0-9A-Za-z-]{1,255}$", var.client_ip_header))
    error_message = "client_ip_header must be the name of a header, with letters, digits and -, such as CF-Connecting-IP, or null."
  }
}

variable "body_inspection_kb" {
  description = "How much of the body of a request AWS WAF reads, in KB: 16, 32, 48 or 64. Without it, 16, or 8 for a load balancer, which the option does not reach. It does not reach an App Runner service either, because AWS WAF refuses the setting for it in a region without App Runner."
  type        = number
  default     = null

  validation {
    condition     = var.body_inspection_kb == null ? true : contains([16, 32, 48, 64], var.body_inspection_kb)
    error_message = "body_inspection_kb must be 16, 32, 48 or 64, or null."
  }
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

  validation {
    condition     = var.tokens.captcha_seconds >= 60 && var.tokens.captcha_seconds <= 259200 && floor(var.tokens.captcha_seconds) == var.tokens.captcha_seconds
    error_message = "tokens.captcha_seconds must be a whole number of seconds from 60 to 259200."
  }

  validation {
    condition     = var.tokens.challenge_seconds >= 300 && var.tokens.challenge_seconds <= 259200 && floor(var.tokens.challenge_seconds) == var.tokens.challenge_seconds
    error_message = "tokens.challenge_seconds must be a whole number of seconds from 300, the least that AWS takes for a challenge, to 259200."
  }

  validation {
    condition     = alltrue([for domain in var.tokens.domains : can(regex("^[0-9A-Za-z_./-]{1,253}$", domain))])
    error_message = "tokens.domains takes domain names, such as example.com, without https:// or a port."
  }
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

  validation {
    condition     = contains([0, 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288, 3653], var.logs.retention_in_days)
    error_message = "logs.retention_in_days must be 1, 3, 5, 7, 14, 30, 60, 90, 120, 150, 180, 365, 400, 545, 731, 1096, 1827, 2192, 2557, 2922, 3288 or 3653, or 0 to keep the log forever."
  }

  validation {
    condition     = var.logs.kms_key_arn == null ? true : can(regex("^arn:aws[a-z-]*:kms:[a-z0-9-]+:[0-9]{12}:key/.+$", var.logs.kms_key_arn))
    error_message = "logs.kms_key_arn must be the ARN of a KMS key, and not of an alias, such as \"arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555\", or null."
  }

  validation {
    condition     = var.scope == "CLOUDFRONT" && var.logs.kms_key_arn != null ? can(regex(":kms:us-east-1:", var.logs.kms_key_arn)) : true
    error_message = "logs.kms_key_arn must be a key in us-east-1 with scope = \"CLOUDFRONT\", where the log group is."
  }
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

  validation {
    condition     = !var.data_protection.enabled || var.data_protection.query_string || length(var.data_protection.headers) > 0
    error_message = "data_protection has nothing to hide: give headers or query_string = true, or turn it off with enabled = false."
  }

  validation {
    condition     = length(var.data_protection.headers) <= 25
    error_message = "data_protection.headers takes up to 25 headers."
  }
}

variable "tags" {
  description = "Tags of the web ACL, the lists of addresses and the log group."
  type        = map(string)
  default     = {}
  nullable    = false
}
