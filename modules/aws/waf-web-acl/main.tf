/**
 * Creates an AWS WAF web ACL, the firewall of web applications, for a CloudFront distribution
 * (`scope = "CLOUDFRONT"`) or for a load balancer or a REST API (`scope = "REGIONAL"`). With a name
 * and a scope alone, it blocks the addresses that AWS saw attacking, the common attacks, the known
 * vulnerabilities and any address that sends more than 2000 requests in five minutes, and keeps for
 * 30 days a log of what it stopped, which hides the query string and the `Cookie` and
 * `Authorization` headers.
 *
 * `managed_rule_groups` adds groups of AWS by a short name, `exceptions` lets a rule of a group pass
 * where a condition matches, `rate_limits` limits the requests of each address, and `rules` takes
 * rules of your own.
 *
 * The module attaches the web ACL to nothing: the module of what it protects takes its `arn`.
 *
 * ```hcl
 * module "web_acl" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/waf-web-acl/vX.Y.Z"
 *
 *   name  = "portal"
 *   scope = "CLOUDFRONT" # "REGIONAL" for a load balancer or a REST API
 * }
 *
 * module "site" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/cloudfront-distribution/vX.Y.Z"
 *
 *   # ...the other arguments of the distribution
 *   web_acl = { arn = module.web_acl.arn }
 * }
 * ```
 *
 * The `load-balancer` module takes the same `web_acl = { arn = module.web_acl.arn }`, of a
 * `REGIONAL` web ACL. A load balancer that cannot reach AWS WAF answers with a 500 error, unless
 * `fail_open = true`, in that `web_acl`, passes the requests on without filtering them. An HTTP API
 * of API Gateway takes no web ACL: put a CloudFront distribution in front of it. A web ACL of
 * CloudFront, with its lists of addresses and its log, is created in us-east-1, without another
 * provider.
 *
 * It blocks from the first apply: until an exception lets it through, a body over 8 KB, such as a
 * file that is sent, gets a 403. On an application that is already in use, rehearse first:
 *
 * 1. Apply with `mode = "count"`. Nothing is blocked or challenged. To rehearse one group while the
 *    others keep blocking, set `count_only = true` in it instead.
 * 2. After the application took real requests, run this query in Logs Insights, on the log group of
 *    the output `log_group_name`. It shows the rule, the method and the path of what was or would be
 *    stopped. Of a request that matches several rules, it shows the first one.
 *
 *    ```text
 *    parse @message /"(?:terminatingRule|nonTerminatingMatchingRules)":\[?\{"ruleId":"(?<matched>[^"]+)"/
 *    | fields coalesce(matched, terminatingRuleId) as rule
 *    | stats count(*) as requests by rule, action, httpRequest.httpMethod, httpRequest.uri
 *    | sort requests desc
 *    ```
 *
 * 3. Write an exception for what is legitimate, and set `mode` back to `"block"`.
 *
 * With `count`, `count_only`, `exceptions` or `rule_actions`, the module reads the groups in AWS, and
 * whoever plans needs `wafv2:DescribeManagedRuleGroup`.
 *
 * These are the rules of `common` that most often stop a legitimate request:
 *
 * | What the client does | Rule that blocks it |
 * | --- | --- |
 * | Sends more than 8,192 bytes of body, such as a file | `SizeRestrictions_BODY` |
 * | Sends SVG, HTML or formatted text | `CrossSiteScripting_BODY` |
 * | Uses more than 2,048 bytes of query string | `SizeRestrictions_QUERYSTRING` |
 * | Sends more than 10,240 bytes of cookies | `SizeRestrictions_Cookie_HEADER` |
 * | Asks for a `.log` or an `.ini`, in the path or in a parameter | `RestrictedExtensions_URIPATH`, `RestrictedExtensions_QUERYARGUMENTS` |
 * | Passes in a parameter a URL with an IP address | `GenericRFI_QUERYARGUMENTS` |
 * | Sends no `User-Agent` | `NoUserAgent_HEADER` |
 *
 * An exception lets one of them pass where it has to, and only there:
 *
 * ```hcl
 * exceptions = {
 *   uploads = { rules = ["SizeRestrictions_BODY"], when = { paths = ["/api/uploads/*"] } }
 * }
 * ```
 *
 * So that someone blocked by mistake has something to report, show the number of the request in the
 * page of the block: AWS WAF puts it in the place of `$${awswaf:request_id:}`. Only `rules` and
 * `rate_limits` take a `response`. What a group or an exception blocks gets no page of the web ACL.
 *
 * ```hcl
 * rate_limits = {
 *   default = {
 *     response = {
 *       status_code  = 429
 *       content_type = "TEXT_HTML"
 *       body         = "<h1>Too many requests</h1><p>If this is a mistake, send us this number: $${awswaf:request_id:}</p>"
 *     }
 *   }
 * }
 * ```
 *
 * What AWS WAF charges, in US$, as of December 2026 ([pricing](https://aws.amazon.com/waf/pricing/)).
 * A price by the month is charged by the hour.
 *
 * | What | Until 2027-01-31 | From 2027-02-01 |
 * | --- | --- | --- |
 * | Web ACL | 5 a month | free |
 * | Each group, limit or rule, and the one of the exceptions | 1 a month | free |
 * | Each protected resource | free | 7.30 a month |
 * | Requests | 0.60 per million | 0.60 per million |
 * | Rules over 1,500 WCU | 0.20 per million requests for each 500 | included up to 2,500 |
 * | Body over the default | 0.30 per million requests for each 16 KB | included |
 * | `captcha` | 0.40 per thousand attempts | included |
 * | `challenge` | 0.40 per million | included |
 * | `bot_control` | 10 a month, plus 1 per million after the first 10 million | included |
 * | `anti_ddos` | 20 a month, plus 0.15 per million | included, and what it blocks is not charged |
 * | Premium groups: ATP, ACFP, API Security, AI Security and Bot Control `TARGETED` | each has its price | 5 per million |
 *
 * Until 2027-01-31, the smallest call costs US$ 9 a month, plus the requests. Its rules weigh 927
 * WCU, under the 1,500 that cost nothing more. From 2027-02-01, web ACLs and rules cost nothing, so
 * one web ACL for several resources no longer saves. Then `anti_ddos` is worth turning on, but the
 * Free and Pro flat-rate plans of CloudFront refuse it. The Free plan takes five rules and no log
 * of AWS WAF: the smallest call fits with `logs = { enabled = false }`, as four rules, and the
 * exceptions take the fifth.
 *
 * A change takes from seconds to a few minutes to reach every point of AWS. Changing `name` or
 * `scope` creates another web ACL, and deletes the log of the old one. Every rule goes to AWS in a
 * single document that the module writes: a change made in the console does not show in a plan, and
 * the next change that Terraform makes writes over it.
 */

locals {
  # What a group asks for and AWS has no default for. The exemption of anti-DDoS is the one that AWS recommends to
  # start with: an API and a static file cannot answer a challenge.
  group_configs = {
    anti_ddos = jsonencode({ AWSManagedRulesAntiDDoSRuleSet = {
      ClientSideActionConfig = { Challenge = {
        UsageOfAction               = "ENABLED"
        Sensitivity                 = "HIGH"
        ExemptUriRegularExpressions = [{ RegexString = "\\/api(\\/|$)|\\.(acc|avi|css|gif|jpe?g|js|mp[34]|ogg|otf|pdf|png|tiff?|ttf|webm|webp|woff2?)$" }]
      } }
      SensitivityToBlock = "LOW"
    } })
    bot_control = jsonencode({ AWSManagedRulesBotControlRuleSet = { InspectionLevel = "COMMON" } })
  }
  # The one of the caller, or else the one of the module, chosen as text: as values, Terraform would give the two one
  # type, which turns a boolean of the caller into a string or fails the plan.
  configs = { for key, group in local.groups : key => group.config != null ? group.config : lookup(local.group_configs, key, null) }

  # Behind a proxy, a condition that looks at an address looks at the header. A request without a valid address in it
  # matches no condition, and counts towards a limit.
  forwarded_ip = var.client_ip_header == null ? null : { HeaderName = var.client_ip_header, FallbackBehavior = "NO_MATCH" }

  actions = { for action in ["allow", "block", "captcha", "challenge", "count"] : action => { (title(action)) = {} } }
  # The action of a rule of the module in the mode in use. An allow decides nothing against the request, and stays.
  own_action = { for action in keys(local.actions) : action => var.mode == "count" && action != "allow" ? "count" : action }

  counts = { for key, group in local.groups : key => var.mode == "count" || group.count_only }

  # AWS ignores the override of a rule that the group does not have, and an exception needs the label of its rule, so
  # the module reads the rules of the groups. It reads them too to make each rule of a group that only counts count by
  # itself: counting in the group alone stops at the first rule that would block, and hides the others. Two groups may
  # have a rule of the same name.
  reads_groups = length(var.exceptions) > 0 || anytrue(values(local.counts)) || anytrue([for group in local.groups : length(group.rule_actions) > 0])
  group_rules = merge([
    for key, group in data.aws_wafv2_managed_rule_group.this : {
      for rule in group.rules : "${key}/${rule.name}" => {
        group       = key
        name        = rule.name
        blocks      = try(length(rule.action[0].block), 0) > 0
        only_counts = try(length(rule.action[0].count), 0) > 0
        # The label of a rule is its name, but for the case and one rule. It comes after the group, as in
        # awswaf:managed:aws:core-rule-set:SizeRestrictions_Body: AWS sends no namespace for its own groups.
        label = try(one([
          for label in group.available_labels : label.name
          if lower(try(regex("^awswaf:managed:[^:]+:[^:]+:(.+)$", label.name)[0], "")) == lower(rule.name == "UserAgent_BadBots_HEADER" ? "BadBots_Header" : rule.name)
        ]), null)
      }
    }
  ]...)

  # Each excepted rule, with what the groups say of it and what the conditions of each of its exceptions match.
  excepted = {
    for rule in distinct(flatten([for exception in var.exceptions : exception.rules])) : rule => {
      found   = [for facts in local.group_rules : facts if facts.name == rule]
      matches = [for key, exception in var.exceptions : local.match_of["exception-${key}"] if contains(exception.rules, rule)]
    }
  }

  # The excepted rules of a group that blocks: an exception of a group that only counts has nothing to let through.
  excepted_blocking = [for rule, excepted in local.excepted : rule if !try(local.groups[excepted.found[0].group].count_only, false)]

  # What the web ACL refuses: the names that the groups do not have, or have twice; the rules that cannot be excepted,
  # for which only one that blocks and labels the request on its own can be; and the actions of rules that do not exist.
  unknown_exceptions = [for rule, excepted in local.excepted : rule if length(excepted.found) != 1]
  unfit_exceptions = [
    for rule, excepted in local.excepted : rule
    if contains(flatten([for group in local.groups : keys(group.rule_actions)]), rule) || !alltrue([for facts in excepted.found : facts.blocks && facts.label != null])
  ]
  unknown_rule_actions = flatten([for key, group in local.groups : [for rule in keys(group.rule_actions) : "${key}.${rule}" if !contains(keys(local.group_rules), "${key}/${rule}")]])

  # The actions that the module gives to the rules of each group. The group still counts too, for a rule that AWS adds
  # later.
  overrides = {
    for key, group in local.groups : key => merge(
      { for facts in local.group_rules : facts.name => "count" if facts.group == key && !facts.only_counts && local.counts[key] },
      { for rule, action in group.rule_actions : rule => local.counts[key] ? "count" : action },
      { for rule, excepted in local.excepted : rule => "count" if try(excepted.found[0].group, "") == key },
    )
  }

  # The references to lists of addresses. A condition of ips has two lists, and the conditions of an exception are written
  # once for each of its rules that blocks.
  exception_copies = { for key, exception in var.exceptions : "exception-${key}" => length([for rule in exception.rules : rule if contains(local.excepted_blocking, rule)]) }
  list_references = sum(concat([0], [
    for matcher in local.matchers : (matcher.key == "ips" ? 2 : length(matcher.values)) * lookup(local.exception_copies, matcher.owner, 1)
    if contains(["ips", "ip_set_arns"], matcher.key)
  ]))

  # The JSON of each value of a condition. The statements go as text until the end: Terraform would give the items of a
  # list one type, and add the keys of one statement to the others, as nulls that crash the provider.
  statements = {
    for id, matcher in local.matchers : id => (
      matcher.key == "asns" ? [jsonencode({ AsnMatchStatement = { for name, value in {
        AsnList           = [for asn in matcher.values : tonumber(asn)]
        ForwardedIPConfig = local.forwarded_ip
      } : name => value if value != null } })] :
      matcher.key == "countries" ? [for countries in chunklist(matcher.values, 50) : jsonencode({ GeoMatchStatement = { for name, value in {
        CountryCodes      = countries
        ForwardedIPConfig = local.forwarded_ip
      } : name => value if value != null } })] :
      matcher.key == "ips" || matcher.key == "ip_set_arns" ? [
        for arn in(matcher.key == "ips" ? [for key, set in local.ip_sets : aws_wafv2_ip_set.this[key].arn if set.id == id] : matcher.values) :
        jsonencode({ IPSetReferenceStatement = { for name, value in {
          ARN                    = arn
          IPSetForwardedIPConfig = local.forwarded_ip == null ? null : merge(local.forwarded_ip, { Position = "FIRST" })
        } : name => value if value != null } })
      ] :
      matcher.key == "labels" ? [for label in matcher.values : jsonencode({ LabelMatchStatement = { Scope = endswith(label, ":") ? "NAMESPACE" : "LABEL", Key = label } })] :
      [for value in matcher.values : jsonencode({ ByteMatchStatement = {
        FieldToMatch = jsondecode(
          matcher.key == "paths" ? "{\"UriPath\":{}}" :
          matcher.key == "methods" ? "{\"Method\":{}}" :
          jsonencode({ SingleHeader = { Name = matcher.key == "hosts" ? "host" : lower(trimprefix(matcher.key, "header:")) } })
        )
        PositionalConstraint = startswith(value, "*") && endswith(value, "*") ? "CONTAINS" : startswith(value, "*") ? "ENDS_WITH" : endswith(value, "*") ? "STARTS_WITH" : "EXACTLY"
        SearchString         = contains(["paths", "methods"], matcher.key) ? trim(value, "*") : lower(trim(value, "*"))
        TextTransformations = [
          for priority, type in(matcher.key == "paths" ? ["URL_DECODE", "NORMALIZE_PATH"] : matcher.key == "methods" ? ["NONE"] : ["LOWERCASE"]) : { Priority = priority, Type = type }
        ]
      } })]
    )
  }

  # The statements that hold others, which format() fills with their text.
  and_statement = "{\"AndStatement\":{\"Statements\":[%s]}}"
  or_statement  = "{\"OrStatement\":{\"Statements\":[%s]}}"
  not_statement = "{\"NotStatement\":{\"Statement\":%s}}"

  # Any of the values of a condition, then all the conditions of a block, then what the rule matches. AWS refuses an And
  # or an Or of a single statement, and one right inside another of its kind.
  any_of = { for id, list in local.statements : id => length(list) == 1 ? list[0] : format(local.or_statement, join(",", list)) }
  sides = {
    for owner, sides in local.conditions : owner => {
      for side, block in sides : side => [for key in keys(block) : local.any_of["${owner}/${side}/${key}"]]
    }
  }
  parts = {
    for owner, sides in local.sides : owner => concat(sides.when, length(sides.unless) == 0 ? [] : [
      format(local.not_statement, length(sides.unless) == 1 ? sides.unless[0] : format(local.and_statement, join(",", sides.unless)))
    ])
  }
  match_of = { for owner, parts in local.parts : owner => length(parts) == 0 ? null : length(parts) == 1 ? parts[0] : format(local.and_statement, join(",", parts)) }

  # What a block answers in the place of 403, by the name of the rule.
  responses = merge(
    { for rule in var.rules : rule.name => rule.response },
    { for key, limit in local.rate_limits : "rate-limit-${key}" => limit.response },
  )
  # The same, as the action of the rule takes it. Only a block answers, and in count mode no rule blocks.
  answers = {
    for name, response in local.responses : name => response == null || var.mode == "count" ? {} : { CustomResponse = {
      for key, value in { ResponseCode = response.status_code, CustomResponseBodyKey = response.body == null ? null : name } : key => value if value != null
    } }
  }

  # One rule for every exception: the label of the excepted rule, outside of each of its exceptions. One Not for each
  # exception, and not an Or of them: AWS refuses an Or inside an Or, which a condition with two paths is. A label that
  # is not found is refused by the web ACL.
  outside_exceptions = [
    for rule in local.excepted_blocking : format(local.and_statement, join(",", concat(
      [jsonencode({ LabelMatchStatement = { Scope = "LABEL", Key = try(coalesce(local.excepted[rule].found[0].label), "missing") } })],
      [for match in local.excepted[rule].matches : format(local.not_statement, match)],
    )))
  ]

  # One JSON with every rule. The priority of each one comes from its kind.
  rule_list = concat(
    [for index, rule in var.rules : {
      name      = rule.name
      priority  = (rule.after_managed_rules ? 6000 : 0) + index
      statement = rule.statement == null ? local.match_of[rule.name] : rule.statement
      action = jsonencode(merge(
        { Action = { (title(local.own_action[rule.action])) = merge(
          local.answers[rule.name],
          length(rule.request_headers) == 0 || local.own_action[rule.action] == "block" ? {} : { CustomRequestHandling = {
            InsertHeaders = [for name, value in rule.request_headers : { Name = name, Value = value }]
          } },
        ) } },
        length(rule.adds_labels) == 0 ? {} : { RuleLabels = [for label in rule.adds_labels : { Name = label }] },
      ))
    }],
    [for index, key in keys(local.rate_limits) : {
      name     = "rate-limit-${key}"
      priority = 2000 + index
      statement = jsonencode({ RateBasedStatement = { for name, value in {
        Limit               = local.rate_limits[key].requests
        EvaluationWindowSec = local.rate_limits[key].window_seconds
        AggregateKeyType    = var.client_ip_header == null ? "IP" : "FORWARDED_IP"
        ForwardedIPConfig   = var.client_ip_header == null ? null : { HeaderName = var.client_ip_header, FallbackBehavior = "MATCH" }
        ScopeDownStatement  = local.match_of["rate-limit-${key}"] == null ? null : jsondecode(local.match_of["rate-limit-${key}"])
      } : name => value if value != null } })
      action = jsonencode({ Action = { (title(local.own_action[local.rate_limits[key].action])) = local.answers["rate-limit-${key}"] } })
    }],
    [for key, group in local.groups : {
      name     = "managed-${key}"
      priority = group.priority
      statement = jsonencode({ ManagedRuleGroupStatement = { for name, value in {
        VendorName              = group.vendor_name
        Name                    = group.name
        Version                 = group.version
        ScopeDownStatement      = local.match_of["managed-${key}"] == null ? null : jsondecode(local.match_of["managed-${key}"])
        RuleActionOverrides     = length(local.overrides[key]) == 0 ? null : [for rule, action in local.overrides[key] : { Name = rule, ActionToUse = local.actions[action] }]
        ManagedRuleGroupConfigs = local.configs[key] == null ? null : [jsondecode(local.configs[key])]
      } : name => value if value != null } })
      action = local.counts[key] ? "{\"OverrideAction\":{\"Count\":{}}}" : "{\"OverrideAction\":{\"None\":{}}}"
    }],
    length(local.outside_exceptions) == 0 ? [] : [{
      name      = "outside-exceptions"
      priority  = 5000
      statement = length(local.outside_exceptions) == 1 ? local.outside_exceptions[0] : format(local.or_statement, join(",", local.outside_exceptions))
      action    = jsonencode({ Action = local.actions[local.own_action["block"]] })
    }],
  )

  rule_json = "[${join(",", [
    for rule in local.rule_list : jsonencode(merge(
      {
        Name             = rule.name
        Priority         = rule.priority
        Statement        = jsondecode(rule.statement)
        VisibilityConfig = { CloudWatchMetricsEnabled = true, MetricName = rule.name, SampledRequestsEnabled = true }
      },
      jsondecode(rule.action),
    ))
  ])}]"
}

# The rules of each group, with their labels.
data "aws_wafv2_managed_rule_group" "this" {
  for_each = local.reads_groups ? local.groups : {}

  region       = local.region
  name         = each.value.name
  vendor_name  = each.value.vendor_name
  version_name = each.value.version
  scope        = var.scope
}

resource "aws_wafv2_web_acl" "this" {
  region    = local.region
  name      = var.name
  scope     = var.scope
  rule_json = local.rule_json

  token_domains = length(var.tokens.domains) == 0 ? null : var.tokens.domains
  tags          = var.tags

  default_action {
    dynamic "allow" {
      for_each = var.default_action == "allow" ? [1] : []
      content {}
    }
    dynamic "block" {
      for_each = var.default_action == "block" ? [1] : []
      content {}
    }
  }

  dynamic "custom_response_body" {
    for_each = { for name, response in local.responses : name => response if response == null ? false : response.body != null }

    content {
      key          = custom_response_body.key
      content      = custom_response_body.value.body
      content_type = custom_response_body.value.content_type
    }
  }

  captcha_config {
    immunity_time_property {
      immunity_time = var.tokens.captcha_seconds
    }
  }

  challenge_config {
    immunity_time_property {
      immunity_time = var.tokens.challenge_seconds
    }
  }

  dynamic "association_config" {
    for_each = var.body_inspection_kb == null ? [] : ["KB_${var.body_inspection_kb}"]

    content {
      request_body {
        dynamic "cloudfront" {
          for_each = var.scope == "CLOUDFRONT" ? [1] : []
          content {
            default_size_inspection_limit = association_config.value
          }
        }
        dynamic "api_gateway" {
          for_each = var.scope == "REGIONAL" ? [1] : []
          content {
            default_size_inspection_limit = association_config.value
          }
        }
        dynamic "cognito_user_pool" {
          for_each = var.scope == "REGIONAL" ? [1] : []
          content {
            default_size_inspection_limit = association_config.value
          }
        }
        dynamic "verified_access_instance" {
          for_each = var.scope == "REGIONAL" ? [1] : []
          content {
            default_size_inspection_limit = association_config.value
          }
        }
      }
    }
  }

  # The mask of the log and of the samples. The redacted_fields of the log configuration is not used: removing
  # all of them leaves the mask in AWS (https://github.com/hashicorp/terraform-provider-aws/issues/41778).
  dynamic "data_protection_config" {
    for_each = var.data_protection.enabled ? [1] : []

    content {
      dynamic "data_protection" {
        for_each = var.data_protection.headers

        content {
          action = "SUBSTITUTION"

          field {
            field_type = "SINGLE_HEADER"
            field_keys = [lower(data_protection.value)]
          }
        }
      }

      dynamic "data_protection" {
        for_each = var.data_protection.query_string ? [1] : []

        content {
          action = "SUBSTITUTION"

          field {
            field_type = "QUERY_STRING"
          }
        }
      }
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = var.name
    sampled_requests_enabled   = true
  }

  # A web ACL with a new name exists before the old one leaves what it protects. It also puts the lists of addresses
  # in the right order to be deleted.
  lifecycle {
    create_before_destroy = true

    precondition {
      condition     = length(local.rule_list) > 0
      error_message = "The web ACL must have at least one rule: a group, a limit or one of rules."
    }
    precondition {
      condition     = length(local.unknown_exceptions) == 0
      error_message = "exceptions name rules that no group has, or that more than one has: ${join(", ", local.unknown_exceptions)}. Write each name as the group of AWS has it."
    }
    precondition {
      condition     = length(local.unfit_exceptions) == 0
      error_message = "exceptions name a rule that is also in rule_actions, that does not block or that adds no label of its own: ${join(", ", local.unfit_exceptions)}. To let such a rule pass, use unless in its group, or rule_actions."
    }
    precondition {
      condition     = length(local.unknown_rule_actions) == 0
      error_message = "rule_actions names a rule that its group does not have: ${join(", ", local.unknown_rule_actions)}. Write each name as the group of AWS has it."
    }
    precondition {
      condition     = local.list_references <= 50
      error_message = "The web ACL refers to ${local.list_references} lists of addresses, and AWS takes 50. Each condition of ips takes two, and an exception writes its conditions once for each of its rules: join conditions, or give ip_set_arns a list of your own."
    }
  }
}
