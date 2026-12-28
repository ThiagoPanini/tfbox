mock_provider "aws" {}

variables {
  name  = "portal"
  scope = "CLOUDFRONT"
}

run "applies_the_rules_in_their_order_before_or_after_the_groups" {
  command = plan

  variables {
    rules = [
      { name = "first", action = "allow", when = { paths = ["/a"] } },
      { name = "last", action = "block", after_managed_rules = true, when = { paths = ["/b"] } },
      { name = "second", action = "count", when = { paths = ["/c"] }, adds_labels = ["hosting", "beta"] },
      { name = "third", action = "captcha", when = { paths = ["/d"] } },
      { name = "fourth", action = "challenge", statement = "{\"SizeConstraintStatement\":{\"FieldToMatch\":{\"QueryString\":{}},\"ComparisonOperator\":\"GT\",\"Size\":4096,\"TextTransformations\":[{\"Priority\":0,\"Type\":\"NONE\"}]}}" },
    ]
  }

  assert {
    condition     = jsonencode({ for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name => rule.Priority if !startswith(rule.Name, "managed-") && !startswith(rule.Name, "rate-limit-") }) == jsonencode({ first = 0, last = 6001, second = 2, third = 3, fourth = 4 })
    error_message = "The rules of the caller must keep their order, and the ones of after_managed_rules come after the groups."
  }

  assert {
    condition     = [for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : keys(rule.Action)[0] if contains(["first", "second", "third", "fourth", "last"], rule.Name)] == ["Allow", "Block", "Count", "Captcha", "Challenge"]
    error_message = "Each rule must have its action."
  }

  assert {
    condition     = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.RuleLabels if rule.Name == "second"])) == jsonencode([{ Name = "hosting" }, { Name = "beta" }])
    error_message = "adds_labels must be the labels of the rule."
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if rule.Name == "fourth"])) == jsonencode({
      SizeConstraintStatement = { FieldToMatch = { QueryString = {} }, ComparisonOperator = "GT", Size = 4096, TextTransformations = [{ Priority = 0, Type = "NONE" }] }
    })
    error_message = "statement must go as written."
  }
}

run "answers_and_adds_headers_as_told" {
  command = plan

  variables {
    rules = [
      { name = "legal", action = "block", when = { countries = ["CU"] }, response = { status_code = 451, body = "{}", content_type = "APPLICATION_JSON" } },
      { name = "plain", action = "block", when = { countries = ["IR"] }, response = { status_code = 418 } },
      { name = "tagged", action = "count", when = { countries = ["BR"] }, request_headers = { visitor = "brazil" } },
    ]
  }

  assert {
    condition = jsonencode([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Action if contains(["legal", "plain", "tagged"], rule.Name)]) == jsonencode([
      { Block = { CustomResponse = { ResponseCode = 451, CustomResponseBodyKey = "legal" } } },
      { Block = { CustomResponse = { ResponseCode = 418 } } },
      { Count = { CustomRequestHandling = { InsertHeaders = [{ Name = "visitor", Value = "brazil" }] } } },
    ])
    error_message = "A block answers with its response, and a request that goes on takes the headers."
  }

  assert {
    condition     = [for body in aws_wafv2_web_acl.this.custom_response_body : "${body.key} ${body.content_type} ${body.content}"] == ["legal APPLICATION_JSON {}"]
    error_message = "Only the responses with a body have one in the web ACL."
  }
}

run "refuses_a_rule_name_with_other_characters" {
  command = plan

  variables {
    rules = [{ name = "my rule", action = "block", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_two_rules_of_the_same_name" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { methods = ["GET"] } }, { name = "x", action = "count", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_name_kept_for_aws" {
  command = plan

  variables {
    rules = [{ name = "AWSThing", action = "block", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_name_kept_for_shield" {
  command = plan

  variables {
    rules = [{ name = "shield_all", action = "block", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_name_kept_for_prefm" {
  command = plan

  variables {
    rules = [{ name = "PreFM-first", action = "block", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_name_kept_for_postfm" {
  command = plan

  variables {
    rules = [{ name = "postfm-last", action = "block", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_name_kept_for_the_groups" {
  command = plan

  variables {
    rules = [{ name = "Managed-extra", action = "block", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_name_kept_for_the_limits" {
  command = plan

  variables {
    rules = [{ name = "rate-limit-login", action = "block", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_name_kept_for_the_lists_of_exceptions" {
  command = plan

  variables {
    rules = [{ name = "exception-uploads", action = "block", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_name_kept_for_the_exceptions" {
  command = plan

  variables {
    rules = [{ name = "Outside-Exceptions", action = "block", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_name_kept_for_all_requests" {
  command = plan

  variables {
    rules = [{ name = "All", action = "block", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_name_kept_for_the_default_action" {
  command = plan

  variables {
    rules = [{ name = "Default_Action", action = "block", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_name_kept_for_a_list_of_addresses" {
  command = plan

  variables {
    rules = [{ name = "admin-unless", action = "block", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_action_that_aws_does_not_have" {
  command = plan

  variables {
    rules = [{ name = "x", action = "deny", when = { methods = ["GET"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_without_conditions_or_statement" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block" }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_rule_with_conditions_and_statement" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { methods = ["GET"] }, statement = "{\"GeoMatchStatement\":{\"CountryCodes\":[\"BR\"]}}" }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_statement_that_is_not_json" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", statement = "GeoMatchStatement" }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_statement_with_two_keys" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", statement = "{\"ByteMatchStatement\":{},\"XssMatchStatement\":{}}" }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_statement_of_no_type_of_aws" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", statement = "{\"PathMatchStatement\":{}}" }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_statement_of_a_group_of_aws" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", statement = "{\"ManagedRuleGroupStatement\":{\"VendorName\":\"AWS\",\"Name\":\"AWSManagedRulesSQLiRuleSet\"}}" }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_statement_of_a_group_of_your_own" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", statement = "{\"RuleGroupReferenceStatement\":{\"ARN\":\"x\"}}" }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_null_byte_match_statement" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", statement = "{\"NotStatement\":{\"Statement\":{\"ByteMatchStatement\": null}}}" }]
  }

  expect_failures = [var.rules]
}

run "refuses_the_answer_of_a_rule_that_does_not_block" {
  command = plan

  variables {
    rules = [{ name = "x", action = "count", when = { methods = ["GET"] }, response = { status_code = 403 } }]
  }

  expect_failures = [var.rules]
}

run "refuses_headers_on_a_rule_that_blocks" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { methods = ["GET"] }, request_headers = { seen = "yes" } }]
  }

  expect_failures = [var.rules]
}

run "refuses_more_than_ten_headers" {
  command = plan

  variables {
    rules = [{ name = "x", action = "count", when = { methods = ["GET"] }, request_headers = { for i in range(11) : "header-${i}" => "yes" } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_header_name_with_a_space" {
  command = plan

  variables {
    rules = [{ name = "x", action = "count", when = { methods = ["GET"] }, request_headers = { "seen by" = "waf" } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_label_with_other_characters" {
  command = plan

  variables {
    rules = [{ name = "x", action = "count", when = { methods = ["GET"] }, adds_labels = ["my label"] }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_label_with_a_word_that_aws_keeps" {
  command = plan

  variables {
    rules = [{ name = "x", action = "count", when = { methods = ["GET"] }, adds_labels = ["app:managed:x"] }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_label_with_more_than_five_namespaces" {
  command = plan

  variables {
    rules = [{ name = "x", action = "count", when = { methods = ["GET"] }, adds_labels = ["a:b:c:d:e:f:g"] }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_status_of_a_rule_below_200" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { methods = ["GET"] }, response = { status_code = 199 } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_status_of_a_rule_above_599" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { methods = ["GET"] }, response = { status_code = 600 } }]
  }

  expect_failures = [var.rules]
}

run "refuses_an_empty_body_of_a_rule" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { methods = ["GET"] }, response = { status_code = 403, body = "" } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_body_of_a_rule_over_4096_characters" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { methods = ["GET"] }, response = { status_code = 403, body = join("", [for i in range(373) : "go away, x "]) } }]
  }

  expect_failures = [var.rules]
}

run "refuses_another_content_type_of_a_rule" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { methods = ["GET"] }, response = { status_code = 403, body = "a", content_type = "HTML" } }]
  }

  expect_failures = [var.rules]
}

run "takes_names_statements_headers_and_labels_at_their_limits" {
  command = plan

  variables {
    rules = [
      { name = "awning-rate-limit-exception-managed_all", action = "count", when = { methods = ["GET"] }, adds_labels = ["a:b:c:d:e:waffle"] },
      {
        name            = "a1234567890123456789012345678901234567890123456789"
        action          = "count"
        statement       = "{\"ByteMatchStatement\":{\"SearchString\":\"\\\"ByteMatchStatement\\\": null\",\"FieldToMatch\":{\"Method\":{}},\"PositionalConstraint\":\"CONTAINS\",\"TextTransformations\":[{\"Priority\":0,\"Type\":\"NONE\"}]}}"
        request_headers = { for i in range(10) : "h.${i}_$-" => "yes" }
      },
      { name = "answered", action = "block", when = { methods = ["GET"] }, response = { status_code = 599, body = join("", [for i in range(512) : "12345678"]) } },
    ]
  }

  assert {
    condition     = length([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule if contains(["answered", "awning-rate-limit-exception-managed_all", "a1234567890123456789012345678901234567890123456789"], rule.Name)]) == 3
    error_message = "What is at the limit must be accepted."
  }
}

run "keeps_as_written_what_aws_fills_in_answers_and_headers" {
  command = plan

  variables {
    rules = [
      { name = "blocked", action = "block", when = { methods = ["PUT"] }, response = { status_code = 403, body = "Request $${awswaf:request_id:} from $${awswaf:ip:}" } },
      { name = "told", action = "count", when = { methods = ["GET"] }, request_headers = { bot = "$${awswaf:managed:aws:bot-control:bot:category:}" } },
    ]
  }

  assert {
    condition = (
      [for body in aws_wafv2_web_acl.this.custom_response_body : body.content] == ["Request $${awswaf:request_id:} from $${awswaf:ip:}"] &&
      one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Action.Count.CustomRequestHandling.InsertHeaders[0].Value if rule.Name == "told"]) == "$${awswaf:managed:aws:bot-control:bot:category:}"
    )
    error_message = "The texts that AWS fills with values of the request must go as written."
  }
}
