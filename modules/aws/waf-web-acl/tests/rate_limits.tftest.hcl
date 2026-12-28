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
