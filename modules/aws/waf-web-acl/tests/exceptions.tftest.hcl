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
    label_namespace = null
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

run "blocks_outside_the_paths_of_an_exception_what_its_rule_labels" {
  command = plan

  variables {
    exceptions = { uploads = { rules = ["SizeRestrictions_BODY"], when = { paths = ["/api/uploads/*"] } } }
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement.ManagedRuleGroupStatement.RuleActionOverrides if rule.Name == "managed-common"])) == jsonencode([
      { Name = "SizeRestrictions_BODY", ActionToUse = { Count = {} } },
    ])
    error_message = "The excepted rule must only count in its group, which still labels the request."
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule if rule.Name == "outside-exceptions"])) == jsonencode({
      Name     = "outside-exceptions"
      Priority = 5000
      Action   = { Block = {} }
      Statement = { AndStatement = { Statements = [
        { LabelMatchStatement = { Scope = "LABEL", Key = "awswaf:managed:aws:core-rule-set:SizeRestrictions_Body" } },
        { NotStatement = { Statement = { ByteMatchStatement = { FieldToMatch = { UriPath = {} }, PositionalConstraint = "STARTS_WITH", SearchString = "/api/uploads/", TextTransformations = [{ Priority = 0, Type = "URL_DECODE" }, { Priority = 1, Type = "NORMALIZE_PATH" }] } } } },
      ] } }
      VisibilityConfig = { CloudWatchMetricsEnabled = true, MetricName = "outside-exceptions", SampledRequestsEnabled = true }
    })
    error_message = "One rule must block what has the label of the excepted rule outside of the paths."
  }
}

run "takes_several_rules_and_several_exceptions_of_a_rule_in_one_rule" {
  command = plan

  variables {
    exceptions = {
      uploads = { rules = ["SizeRestrictions_BODY", "CrossSiteScripting_BODY"], when = { paths = ["/api/uploads/*", "/api/import"] } }
      posts   = { rules = ["CrossSiteScripting_BODY"], when = { paths = ["/admin/posts/*"], methods = ["POST"] } }
    }
  }

  assert {
    condition = [
      for each_rule in one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement.OrStatement.Statements if rule.Name == "outside-exceptions"]) :
      join(" ", concat([each_rule.AndStatement.Statements[0].LabelMatchStatement.Key], [for statement in slice(each_rule.AndStatement.Statements, 1, length(each_rule.AndStatement.Statements)) : join("+", keys(statement.NotStatement.Statement))]))
    ] == ["awswaf:managed:aws:core-rule-set:CrossSiteScripting_Body AndStatement OrStatement", "awswaf:managed:aws:core-rule-set:SizeRestrictions_Body OrStatement"]
    error_message = "Each rule must be blocked outside of each of its exceptions, one Not for each one."
  }

  assert {
    condition     = [for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name if rule.Priority == 5000] == ["outside-exceptions"]
    error_message = "All the exceptions must take a single rule."
  }
}

run "finds_the_label_of_a_rule_that_does_not_have_the_name_of_its_rule" {
  command = plan

  variables {
    exceptions = { bots = { rules = ["UserAgent_BadBots_HEADER"], when = { paths = ["/feed"] } } }
  }

  assert {
    condition     = one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement.AndStatement.Statements[0].LabelMatchStatement.Key if rule.Name == "outside-exceptions"]) == "awswaf:managed:aws:core-rule-set:BadBots_Header"
    error_message = "UserAgent_BadBots_HEADER adds the label BadBots_Header."
  }
}

run "refuses_an_exception_of_a_rule_that_no_group_has" {
  command = plan

  variables {
    exceptions = { x = { rules = ["SizeRestriction_BODY"], when = { paths = ["/a"] } } }
  }

  expect_failures = [aws_wafv2_web_acl.this]
}

run "refuses_an_exception_of_a_rule_that_two_groups_have" {
  command = plan

  variables {
    managed_rule_groups = { vendor = { name = "SomeRuleGroup", vendor_name = "Vendor" } }
    exceptions          = { x = { rules = ["CrossSiteScripting_BODY"], when = { paths = ["/a"] } } }
  }

  override_data {
    target = data.aws_wafv2_managed_rule_group.this["vendor"]
    values = {
      label_namespace  = null
      available_labels = [{ name = "awswaf:managed:vendor:some:CrossSiteScripting_Body" }]
      rules            = [{ name = "CrossSiteScripting_BODY", action = [{ allow = [], block = [{ custom_response = [] }], captcha = [], challenge = [], count = [] }] }]
    }
  }

  expect_failures = [aws_wafv2_web_acl.this]
}

run "refuses_an_exception_of_a_rule_that_also_has_an_action_of_the_caller" {
  command = plan

  variables {
    managed_rule_groups = { common = { rule_actions = { SizeRestrictions_BODY = "block" } } }
    exceptions          = { x = { rules = ["SizeRestrictions_BODY"], when = { paths = ["/a"] } } }
  }

  expect_failures = [aws_wafv2_web_acl.this]
}

run "refuses_an_exception_of_a_rule_that_does_not_block" {
  command = plan

  variables {
    exceptions = { x = { rules = ["NewRule_HEADER"], when = { paths = ["/a"] } } }
  }

  expect_failures = [aws_wafv2_web_acl.this]
}

run "refuses_an_exception_of_a_rule_that_challenges" {
  command = plan

  variables {
    exceptions = { x = { rules = ["Suspicious_HEADER"], when = { paths = ["/a"] } } }
  }

  expect_failures = [aws_wafv2_web_acl.this]
}

run "refuses_an_exception_of_a_rule_that_adds_no_label" {
  command = plan

  variables {
    exceptions = { x = { rules = ["Bare_HEADER"], when = { paths = ["/a"] } } }
  }

  expect_failures = [aws_wafv2_web_acl.this]
}

run "refuses_an_exception_key_with_other_characters" {
  command = plan

  variables {
    exceptions = { "my uploads" = { rules = ["SizeRestrictions_BODY"], when = { paths = ["/a"] } } }
  }

  expect_failures = [var.exceptions]
}

run "refuses_an_exception_key_that_ends_like_a_list_of_addresses" {
  command = plan

  variables {
    exceptions = { "uploads-unless" = { rules = ["SizeRestrictions_BODY"], when = { paths = ["/a"] } } }
  }

  expect_failures = [var.exceptions]
}

run "refuses_an_exception_without_rules" {
  command = plan

  variables {
    exceptions = { x = { rules = [], when = { paths = ["/a"] } } }
  }

  expect_failures = [var.exceptions]
}

run "refuses_an_exception_without_conditions" {
  command = plan

  variables {
    exceptions = { x = { rules = ["SizeRestrictions_BODY"], when = {} } }
  }

  expect_failures = [var.exceptions]
}

run "refuses_a_key_that_is_not_a_condition_in_an_exception" {
  command = plan

  variables {
    exceptions = { x = { rules = ["SizeRestrictions_BODY"], when = { path = ["/a"] } } }
  }

  expect_failures = [var.exceptions]
}

run "refuses_a_value_that_aws_does_not_take_in_an_exception" {
  command = plan

  variables {
    exceptions = { x = { rules = ["SizeRestrictions_BODY"], when = { paths = [] } } }
  }

  expect_failures = [var.exceptions]
}

run "refuses_an_address_that_is_not_one_in_an_exception" {
  command = plan

  variables {
    exceptions = { x = { rules = ["SizeRestrictions_BODY"], when = { ips = ["office"] } } }
  }

  expect_failures = [var.exceptions]
}
