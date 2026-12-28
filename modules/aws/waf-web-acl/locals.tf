locals {
  # AWS only has what belongs to a web ACL of CloudFront in us-east-1.
  region = var.scope == "CLOUDFRONT" ? "us-east-1" : null

  # The groups of AWS with a short name, each one at its own priority. AWS asks for anti-DDoS before everything else,
  # and for the paid groups after the free ones.
  known_groups = {
    anti_ddos     = { priority = 1000, name = "AWSManagedRulesAntiDDoSRuleSet", default = false }
    ip_reputation = { priority = 3000, name = "AWSManagedRulesAmazonIpReputationList", default = true }
    anonymous_ip  = { priority = 3010, name = "AWSManagedRulesAnonymousIpList", default = false }
    common        = { priority = 3020, name = "AWSManagedRulesCommonRuleSet", default = true }
    bad_inputs    = { priority = 3030, name = "AWSManagedRulesKnownBadInputsRuleSet", default = true }
    sql           = { priority = 3040, name = "AWSManagedRulesSQLiRuleSet", default = false }
    linux         = { priority = 3050, name = "AWSManagedRulesLinuxRuleSet", default = false }
    unix          = { priority = 3060, name = "AWSManagedRulesUnixRuleSet", default = false }
    windows       = { priority = 3070, name = "AWSManagedRulesWindowsRuleSet", default = false }
    php           = { priority = 3080, name = "AWSManagedRulesPHPRuleSet", default = false }
    wordpress     = { priority = 3090, name = "AWSManagedRulesWordPressRuleSet", default = false }
    admin         = { priority = 3100, name = "AWSManagedRulesAdminProtectionRuleSet", default = false }
    bot_control   = { priority = 4000, name = "AWSManagedRulesBotControlRuleSet", default = false }
  }

  # A short name that is on by default has no item in managed_rule_groups.
  default_group = { enabled = true, count_only = false, name = null, vendor_name = "AWS", version = null, rule_actions = {}, when = {}, unless = {}, config = null }

  # The groups that are on. The ones without a short name come after them, in the order of their keys.
  groups = {
    for key, group in merge({ for key, known in local.known_groups : key => local.default_group if known.default }, var.managed_rule_groups) :
    key => merge(group, {
      name     = coalesce(group.name, try(local.known_groups[key].name, null))
      priority = try(local.known_groups[key].priority, 3500 + index(keys(var.managed_rule_groups), key))
    }) if group.enabled
  }

  # The limit of the whole site is on unless the key default turns it off.
  default_limit = { enabled = true, requests = 2000, window_seconds = 300, when = {}, unless = {}, action = "block", response = null }
  rate_limits   = { for key, limit in merge({ default = local.default_limit }, var.rate_limits) : key => limit if limit.enabled }

  # Every block of conditions, by the name of the rule that has it.
  conditions = merge(
    { for rule in var.rules : rule.name => { when = rule.when, unless = rule.unless } },
    { for key, limit in local.rate_limits : "rate-limit-${key}" => { when = limit.when, unless = limit.unless } },
    { for key, group in local.groups : "managed-${key}" => { when = group.when, unless = group.unless } },
    { for key, exception in var.exceptions : "exception-${key}" => { when = exception.when, unless = {} } },
  )

  # Every key of every block of conditions.
  matchers = {
    for matcher in flatten([
      for owner, sides in local.conditions : [
        for side, block in sides : [
          for key, values in block : { id = "${owner}/${side}/${key}", owner = owner, side = side, key = key, values = values }
        ]
      ]
    ]) : matcher.id => matcher
  }

  # A condition of addresses always has its two lists, even if one is empty: the first IPv6 address does not
  # change the rules, and an address that is only known at the apply is accepted.
  ip_sets = merge([
    for id, matcher in local.matchers : {
      for family in ["ipv4", "ipv6"] : join("-", compact([matcher.owner, matcher.side == "unless" ? "unless" : "", family])) => {
        id     = id
        family = upper(family)
        addresses = [
          for ip in matcher.values :
          "${cidrhost(strcontains(ip, "/") ? ip : "${ip}/${family == "ipv4" ? 32 : 128}", 0)}/${try(split("/", ip)[1], family == "ipv4" ? 32 : 128)}"
          if strcontains(ip, ":") == (family == "ipv6")
        ]
      }
    } if matcher.key == "ips"
  ]...)
}
