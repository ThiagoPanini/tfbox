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
