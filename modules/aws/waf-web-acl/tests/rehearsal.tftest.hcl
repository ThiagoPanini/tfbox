# The reads of the groups answer during the plan, and so do the ARNs of the resources, which the plan validates.
mock_provider "aws" {
  override_during = plan

  mock_resource "aws_wafv2_web_acl" {
    defaults = { arn = "arn:aws:wafv2:us-east-1:123456789012:global/webacl/portal/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:aws-waf-logs-portal" }
  }
}

# What AWS says of some rules of the common group. The case of a label is not the one of the name of its rule, and one of
# them does not even have the same words.
override_data {
  target = data.aws_wafv2_managed_rule_group.this["common"]
  values = {
    region          = "ca-central-1"
    label_namespace = "awswaf:managed:aws:core-rule-set:"
    available_labels = [
      { name = "awswaf:managed:aws:core-rule-set:SizeRestrictions_Body" },
      { name = "awswaf:managed:aws:core-rule-set:CrossSiteScripting_Body" },
      { name = "awswaf:managed:aws:core-rule-set:BadBots_Header" },
      { name = "awswaf:managed:aws:core-rule-set:NewRule_Header" },
      { name = "awswaf:managed:aws:core-rule-set:Suspicious_Header" },
    ]
    rules = [
      { name = "SizeRestrictions_BODY", action = [{ allow = [], block = [{ custom_response = [] }], captcha = [], challenge = [], count = [] }] },
      { name = "CrossSiteScripting_BODY", action = [{ allow = [], block = [{ custom_response = [] }], captcha = [], challenge = [], count = [] }] },
      { name = "UserAgent_BadBots_HEADER", action = [{ allow = [], block = [{ custom_response = [] }], captcha = [], challenge = [], count = [] }] },
      { name = "NewRule_HEADER", action = [{ allow = [], block = [], captcha = [], challenge = [], count = [{ custom_request_handling = [] }] }] },
      { name = "Suspicious_HEADER", action = [{ allow = [], block = [], captcha = [], challenge = [{ custom_request_handling = [] }], count = [] }] },
      { name = "Bare_HEADER", action = [{ allow = [], block = [{ custom_response = [] }], captcha = [], challenge = [], count = [] }] },
    ]
  }
}

variables {
  name  = "portal"
  scope = "CLOUDFRONT"
}

run "rehearses_without_blocking_or_challenging_anything" {
  command = plan

  variables {
    scope               = "REGIONAL"
    mode                = "count"
    managed_rule_groups = { common = { rule_actions = { Bare_HEADER = "captcha" } } }
    exceptions          = { uploads = { rules = ["SizeRestrictions_BODY"], when = { paths = ["/api/uploads/*"] } } }
    rate_limits         = { login = { requests = 100, action = "captcha" }, api = { response = { status_code = 429 } } }
    rules = [
      { name = "office", action = "allow", when = { countries = ["BR"] } },
      { name = "block", action = "block", when = { countries = ["CU"] }, response = { status_code = 451 } },
      { name = "captcha", action = "captcha", when = { countries = ["IR"] } },
      { name = "challenge", action = "challenge", when = { countries = ["KP"] }, request_headers = { visitor = "far" } },
    ]
  }

  assert {
    condition = jsonencode({ for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name => try(keys(rule.Action)[0], "group ${keys(rule.OverrideAction)[0]}") }) == jsonencode({
      office             = "Allow"
      block              = "Count"
      captcha            = "Count"
      challenge          = "Count"
      rate-limit-api     = "Count"
      rate-limit-default = "Count"
      rate-limit-login   = "Count"
      managed-bad_inputs = "group Count"
      managed-common     = "group Count"

      managed-ip_reputation = "group Count"
      outside-exceptions    = "Count"
    })
    error_message = "Nothing may block or challenge in a rehearsal, and allow stays."
  }

  assert {
    condition     = jsonencode([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Action if contains(["block", "rate-limit-api"], rule.Name)]) == jsonencode([{ Count = {} }, { Count = {} }])
    error_message = "A rule that only counts does not answer."
  }

  assert {
    condition = sort([
      for override in one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement.ManagedRuleGroupStatement.RuleActionOverrides if rule.Name == "managed-common"]) :
      "${override.Name} ${keys(override.ActionToUse)[0]}"
    ]) == tolist(["Bare_HEADER Count", "CrossSiteScripting_BODY Count", "SizeRestrictions_BODY Count", "Suspicious_HEADER Count", "UserAgent_BadBots_HEADER Count"])
    error_message = "Each rule of a group must count by itself: counting in the group alone stops at the first rule that would block."
  }
}

run "counts_one_group_with_the_others_blocking" {
  command = plan

  variables {
    managed_rule_groups = { common = { count_only = true } }
  }

  assert {
    condition = jsonencode({ for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name => keys(rule.OverrideAction)[0] if startswith(rule.Name, "managed-") }) == jsonencode({
      managed-bad_inputs    = "None"
      managed-common        = "Count"
      managed-ip_reputation = "None"
    })
    error_message = "count_only must reach its group alone."
  }

  assert {
    condition     = length(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement.ManagedRuleGroupStatement.RuleActionOverrides if rule.Name == "managed-common"])) == 5
    error_message = "Each rule of the group that blocks or challenges must count by itself."
  }
}

run "blocks_nothing_for_an_exception_of_a_group_that_only_counts" {
  command = plan

  variables {
    managed_rule_groups = { common = { count_only = true } }
    exceptions          = { uploads = { rules = ["SizeRestrictions_BODY"], when = { paths = ["/api/uploads/*"] } } }
  }

  assert {
    condition     = !contains([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name], "outside-exceptions")
    error_message = "The exception must not block what its group only counts."
  }
}

run "counts_a_rule_of_the_same_name_in_two_groups" {
  command = plan

  variables {
    managed_rule_groups = {
      common = { count_only = true }
      vendor = { name = "SomeRuleGroup", vendor_name = "Vendor", count_only = true }
    }
  }

  override_data {
    target = data.aws_wafv2_managed_rule_group.this["vendor"]
    values = {
      label_namespace  = "awswaf:managed:vendor:some:"
      available_labels = []
      rules            = [{ name = "CrossSiteScripting_BODY", action = [{ allow = [], block = [{ custom_response = [] }], captcha = [], challenge = [], count = [] }] }]
    }
  }

  assert {
    condition = alltrue([
      for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : contains([for override in rule.Statement.ManagedRuleGroupStatement.RuleActionOverrides : override.Name], "CrossSiteScripting_BODY")
      if contains(["managed-common", "managed-vendor"], rule.Name)
    ])
    error_message = "The rule must count in both groups."
  }
}
