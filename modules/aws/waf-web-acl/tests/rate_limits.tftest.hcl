mock_provider "aws" {}

variables {
  name  = "portal"
  scope = "CLOUDFRONT"
}

run "changes_or_turns_off_the_general_limit" {
  command = plan

  variables {
    rate_limits = { default = { requests = 5000, window_seconds = 600 } }
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if rule.Name == "rate-limit-default"])) == jsonencode({
      RateBasedStatement = { Limit = 5000, EvaluationWindowSec = 600, AggregateKeyType = "IP" }
    })
    error_message = "The default key must be the limit of the whole site."
  }
}

run "has_no_general_limit_when_told" {
  command = plan

  variables {
    rate_limits = { default = { enabled = false } }
  }

  assert {
    condition     = length([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name if startswith(rule.Name, "rate-limit-")]) == 0
    error_message = "enabled = false must take the general limit out."
  }
}

run "adds_limits_with_their_conditions_actions_and_answers" {
  command = plan

  variables {
    rate_limits = {
      robots = { requests = 10, window_seconds = 60, action = "challenge", when = { "header:User-Agent" = ["*bot*"] } }
      login = {
        requests = 100
        when     = { paths = ["/api/auth/*"], methods = ["POST"] }
        response = { status_code = 429, body = "Slow down" }
      }
      health = { unless = { paths = ["/health"] }, action = "count" }
    }
  }

  assert {
    condition     = jsonencode({ for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name => "${rule.Priority} ${keys(rule.Action)[0]}" if startswith(rule.Name, "rate-limit-") }) == jsonencode({ rate-limit-default = "2000 Block", rate-limit-health = "2001 Count", rate-limit-login = "2002 Block", rate-limit-robots = "2003 Challenge" })
    error_message = "The limits go in the order of their keys, each one with its action."
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if rule.Name == "rate-limit-health"])) == jsonencode({
      RateBasedStatement = {
        Limit               = 2000
        EvaluationWindowSec = 300
        AggregateKeyType    = "IP"
        ScopeDownStatement  = { NotStatement = { Statement = { ByteMatchStatement = { FieldToMatch = { UriPath = {} }, PositionalConstraint = "EXACTLY", SearchString = "/health", TextTransformations = [{ Priority = 0, Type = "URL_DECODE" }, { Priority = 1, Type = "NORMALIZE_PATH" }] } } } }
      }
    })
    error_message = "A limit counts only the requests of its conditions, and takes the defaults of the ones it leaves out."
  }

  assert {
    condition     = keys(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement.RateBasedStatement.ScopeDownStatement if rule.Name == "rate-limit-login"]))[0] == "AndStatement"
    error_message = "Every condition of a limit must match."
  }

  assert {
    condition = (
      jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Action if rule.Name == "rate-limit-login"])) == jsonencode({ Block = { CustomResponse = { ResponseCode = 429, CustomResponseBodyKey = "rate-limit-login" } } }) &&
      [for body in aws_wafv2_web_acl.this.custom_response_body : "${body.key} ${body.content_type} ${body.content}"] == ["rate-limit-login TEXT_PLAIN Slow down"]
    )
    error_message = "A limit answers with its response."
  }
}

run "refuses_a_limit_key_with_other_characters" {
  command = plan

  variables {
    rate_limits = { "the login" = {} }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_a_limit_key_that_ends_like_a_list_of_addresses" {
  command = plan

  variables {
    rate_limits = { "login-unless" = {} }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_more_than_ten_limits" {
  command = plan

  variables {
    rate_limits = { for i in range(10) : "limit${i}" => {} }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_less_than_ten_requests" {
  command = plan

  variables {
    rate_limits = { x = { requests = 9 } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_more_than_two_billion_requests" {
  command = plan

  variables {
    rate_limits = { x = { requests = 2000000001 } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_a_fraction_of_a_request" {
  command = plan

  variables {
    rate_limits = { x = { requests = 100.5 } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_another_window" {
  command = plan

  variables {
    rate_limits = { x = { window_seconds = 90 } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_a_limit_that_allows" {
  command = plan

  variables {
    rate_limits = { x = { action = "allow" } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_the_answer_of_a_limit_that_does_not_block" {
  command = plan

  variables {
    rate_limits = { x = { action = "count", response = { status_code = 429 } } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_a_status_of_a_limit_below_200" {
  command = plan

  variables {
    rate_limits = { x = { response = { status_code = 199 } } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_a_status_of_a_limit_above_599" {
  command = plan

  variables {
    rate_limits = { x = { response = { status_code = 600 } } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_an_empty_body_of_a_limit" {
  command = plan

  variables {
    rate_limits = { x = { response = { status_code = 429, body = "" } } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_a_body_of_a_limit_over_4096_characters" {
  command = plan

  variables {
    rate_limits = { x = { response = { status_code = 429, body = join("", [for i in range(373) : "too many, x"]) } } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_another_content_type_of_a_limit" {
  command = plan

  variables {
    rate_limits = { x = { response = { status_code = 429, body = "a", content_type = "text/plain" } } }
  }

  expect_failures = [var.rate_limits]
}

run "takes_ten_limits_and_the_fewest_and_the_most_requests" {
  command = plan

  variables {
    rate_limits = merge(
      { for i in range(8) : "limit${i}" => {} },
      { low = { requests = 10 }, high = { requests = 2000000000 }, off = { enabled = false } },
      { default = { enabled = false } },
    )
  }

  assert {
    condition     = length([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name if startswith(rule.Name, "rate-limit-")]) == 10
    error_message = "Ten limits on must be accepted, whatever the ones that are off."
  }
}

run "refuses_a_key_that_is_not_a_condition_in_a_limit" {
  command = plan

  variables {
    rate_limits = { x = { unless = { path = ["/a"] } } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_a_value_that_aws_does_not_take_in_a_limit" {
  command = plan

  variables {
    rate_limits = { x = { when = { paths = ["admin"] } } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_an_address_that_is_not_one_in_a_limit" {
  command = plan

  variables {
    rate_limits = { x = { unless = { ips = ["office"] } } }
  }

  expect_failures = [var.rate_limits]
}

run "refuses_the_label_of_a_group_in_a_limit" {
  command = plan

  variables {
    rate_limits = { x = { when = { labels = ["awswaf:managed:aws:bot-control:bot:verified"] } } }
  }

  expect_failures = [var.rate_limits]
}
