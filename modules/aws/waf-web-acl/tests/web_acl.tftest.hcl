# A simulated plan has no value for what only the provider knows. The region that it gives to a resource that the module
# leaves without one is the mark of "the region of the provider".
mock_provider "aws" {
  override_during = plan

  mock_resource "aws_wafv2_web_acl" {
    defaults = {
      region                      = "ca-central-1"
      id                          = "00000000-0000-0000-0000-000000000000"
      arn                         = "arn:aws:wafv2:us-east-1:123456789012:global/webacl/portal/00000000-0000-0000-0000-000000000000"
      capacity                    = 927
      application_integration_url = "https://example.sdk.awswaf.com/example/"
    }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:aws-waf-logs-portal" }
  }
}

variables {
  name  = "portal"
  scope = "CLOUDFRONT"
}

run "blocks_common_attacks_and_floods_by_default" {
  command = plan

  assert {
    condition = jsonencode({ for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name => rule }) == jsonencode({
      rate-limit-default = {
        Name             = "rate-limit-default"
        Priority         = 2000
        Statement        = { RateBasedStatement = { Limit = 2000, EvaluationWindowSec = 300, AggregateKeyType = "IP" } }
        Action           = { Block = {} }
        VisibilityConfig = { CloudWatchMetricsEnabled = true, MetricName = "rate-limit-default", SampledRequestsEnabled = true }
      }
      managed-ip_reputation = {
        Name             = "managed-ip_reputation"
        Priority         = 3000
        Statement        = { ManagedRuleGroupStatement = { VendorName = "AWS", Name = "AWSManagedRulesAmazonIpReputationList" } }
        OverrideAction   = { None = {} }
        VisibilityConfig = { CloudWatchMetricsEnabled = true, MetricName = "managed-ip_reputation", SampledRequestsEnabled = true }
      }
      managed-common = {
        Name             = "managed-common"
        Priority         = 3020
        Statement        = { ManagedRuleGroupStatement = { VendorName = "AWS", Name = "AWSManagedRulesCommonRuleSet" } }
        OverrideAction   = { None = {} }
        VisibilityConfig = { CloudWatchMetricsEnabled = true, MetricName = "managed-common", SampledRequestsEnabled = true }
      }
      managed-bad_inputs = {
        Name             = "managed-bad_inputs"
        Priority         = 3030
        Statement        = { ManagedRuleGroupStatement = { VendorName = "AWS", Name = "AWSManagedRulesKnownBadInputsRuleSet" } }
        OverrideAction   = { None = {} }
        VisibilityConfig = { CloudWatchMetricsEnabled = true, MetricName = "managed-bad_inputs", SampledRequestsEnabled = true }
      }
    })
    error_message = "The smallest call must block with the three groups and the limit of 2000 requests in five minutes, got ${aws_wafv2_web_acl.this.rule_json}"
  }

  assert {
    condition = (
      aws_wafv2_web_acl.this.name == "portal" && aws_wafv2_web_acl.this.scope == "CLOUDFRONT" &&
      length(aws_wafv2_web_acl.this.default_action[0].allow) == 1 && length(aws_wafv2_web_acl.this.default_action[0].block) == 0
    )
    error_message = "A request that no rule decides on must pass."
  }

  assert {
    condition = (
      aws_wafv2_web_acl.this.visibility_config[0].cloudwatch_metrics_enabled &&
      aws_wafv2_web_acl.this.visibility_config[0].sampled_requests_enabled &&
      aws_wafv2_web_acl.this.visibility_config[0].metric_name == "portal"
    )
    error_message = "The web ACL must have its metric and samples under its own name."
  }
}

run "lives_in_us_east_1_for_cloudfront" {
  command = plan

  assert {
    condition     = aws_wafv2_web_acl.this.region == "us-east-1"
    error_message = "AWS only has a web ACL of CloudFront in us-east-1."
  }
}

run "lives_in_the_region_of_the_provider_for_a_regional_resource" {
  command = plan

  variables {
    scope = "REGIONAL"
  }

  assert {
    condition     = aws_wafv2_web_acl.this.region == "ca-central-1" && aws_wafv2_web_acl.this.scope == "REGIONAL"
    error_message = "A regional web ACL must go to the region of the provider."
  }
}

run "gives_what_the_protected_resource_takes" {
  command = plan

  assert {
    condition = (
      output.arn == aws_wafv2_web_acl.this.arn && output.id == aws_wafv2_web_acl.this.id && output.name == "portal" &&
      output.capacity == 927 && output.application_integration_url == "https://example.sdk.awswaf.com/example/" &&
      output.log_group_name == "aws-waf-logs-portal" && output.log_group_arn == aws_cloudwatch_log_group.this[0].arn
    )
    error_message = "The outputs must give the web ACL and its log group."
  }
}

run "blocks_what_no_rule_allowed_when_the_default_is_block" {
  command = plan

  variables {
    default_action = "block"
    rules          = [{ name = "partner", action = "allow", when = { ips = ["203.0.113.9"] } }]
  }

  assert {
    condition     = length(aws_wafv2_web_acl.this.default_action[0].block) == 1 && length(aws_wafv2_web_acl.this.default_action[0].allow) == 0
    error_message = "A request that no rule decides on must be blocked."
  }
}

run "refuses_a_web_acl_without_any_rule" {
  command = plan

  variables {
    managed_rule_groups = { common = { enabled = false }, ip_reputation = { enabled = false }, bad_inputs = { enabled = false } }
    rate_limits         = { default = { enabled = false } }
  }

  expect_failures = [aws_wafv2_web_acl.this]
}

run "leaves_the_body_limit_and_the_tokens_of_aws_by_default" {
  command = plan

  assert {
    condition     = length(aws_wafv2_web_acl.this.association_config) == 0 && aws_wafv2_web_acl.this.token_domains == null
    error_message = "Without body_inspection_kb and domains, the web ACL must keep what AWS has."
  }

  assert {
    condition = (
      aws_wafv2_web_acl.this.captcha_config[0].immunity_time_property[0].immunity_time == 300 &&
      aws_wafv2_web_acl.this.challenge_config[0].immunity_time_property[0].immunity_time == 300
    )
    error_message = "A solved challenge is good for 300 seconds."
  }
}

run "keeps_the_tokens_as_told" {
  command = plan

  variables {
    tokens = { domains = ["example.com"], captcha_seconds = 600, challenge_seconds = 900 }
  }

  assert {
    condition = (
      aws_wafv2_web_acl.this.token_domains == toset(["example.com"]) &&
      aws_wafv2_web_acl.this.captcha_config[0].immunity_time_property[0].immunity_time == 600 &&
      aws_wafv2_web_acl.this.challenge_config[0].immunity_time_property[0].immunity_time == 900
    )
    error_message = "tokens must set the domains and the times."
  }
}

run "reads_more_of_the_body_for_a_distribution" {
  command = plan

  variables {
    body_inspection_kb = 64
  }

  assert {
    condition = (
      aws_wafv2_web_acl.this.association_config[0].request_body[0].cloudfront[0].default_size_inspection_limit == "KB_64" &&
      length(aws_wafv2_web_acl.this.association_config[0].request_body[0].api_gateway) == 0 &&
      length(aws_wafv2_web_acl.this.association_config[0].request_body[0].app_runner_service) == 0 &&
      length(aws_wafv2_web_acl.this.association_config[0].request_body[0].cognito_user_pool) == 0 &&
      length(aws_wafv2_web_acl.this.association_config[0].request_body[0].verified_access_instance) == 0
    )
    error_message = "With CLOUDFRONT, the limit is of the distributions alone."
  }
}

run "reads_more_of_the_body_for_the_regional_resources_that_take_it" {
  command = plan

  variables {
    scope              = "REGIONAL"
    body_inspection_kb = 32
  }

  assert {
    condition = (
      length(aws_wafv2_web_acl.this.association_config[0].request_body[0].cloudfront) == 0 &&
      aws_wafv2_web_acl.this.association_config[0].request_body[0].api_gateway[0].default_size_inspection_limit == "KB_32" &&
      length(aws_wafv2_web_acl.this.association_config[0].request_body[0].app_runner_service) == 0 &&
      aws_wafv2_web_acl.this.association_config[0].request_body[0].cognito_user_pool[0].default_size_inspection_limit == "KB_32" &&
      aws_wafv2_web_acl.this.association_config[0].request_body[0].verified_access_instance[0].default_size_inspection_limit == "KB_32"
    )
    error_message = "With REGIONAL, the limit is of every resource that AWS takes it for, which leaves out App Runner."
  }
}

run "refuses_a_name_that_aws_does_not_take" {
  command = plan

  variables {
    name = "my portal"
  }

  expect_failures = [var.name]
}

run "refuses_a_name_over_fifty_characters" {
  command = plan

  variables {
    name = "a12345678901234567890123456789012345678901234567890"
  }

  expect_failures = [var.name]
}

run "refuses_an_empty_name" {
  command = plan

  variables {
    name = ""
  }

  expect_failures = [var.name]
}

run "refuses_the_name_of_a_metric_that_aws_keeps" {
  command = plan

  variables {
    name = "Default_Action"
  }

  expect_failures = [var.name]
}

run "refuses_another_scope" {
  command = plan

  variables {
    scope = "GLOBAL"
  }

  expect_failures = [var.scope]
}

run "refuses_another_mode" {
  command = plan

  variables {
    mode = "monitor"
  }

  expect_failures = [var.mode]
}

run "refuses_another_default_action" {
  command = plan

  variables {
    default_action = "count"
  }

  expect_failures = [var.default_action]
}

run "refuses_an_allow_list_in_a_rehearsal" {
  command = plan

  variables {
    mode           = "count"
    default_action = "block"
  }

  expect_failures = [var.default_action]
}

run "refuses_a_client_ip_header_that_is_not_a_header_name" {
  command = plan

  variables {
    client_ip_header = "X Forwarded For"
  }

  expect_failures = [var.client_ip_header]
}

run "refuses_another_body_limit" {
  command = plan

  variables {
    body_inspection_kb = 24
  }

  expect_failures = [var.body_inspection_kb]
}

run "refuses_a_captcha_good_for_less_than_60_seconds" {
  command = plan

  variables {
    tokens = { captcha_seconds = 59 }
  }

  expect_failures = [var.tokens]
}

run "refuses_a_captcha_good_for_more_than_three_days" {
  command = plan

  variables {
    tokens = { captcha_seconds = 259201 }
  }

  expect_failures = [var.tokens]
}

run "refuses_a_captcha_good_for_a_fraction_of_a_second" {
  command = plan

  variables {
    tokens = { captcha_seconds = 60.5 }
  }

  expect_failures = [var.tokens]
}

run "refuses_a_challenge_good_for_less_than_300_seconds" {
  command = plan

  variables {
    tokens = { challenge_seconds = 299 }
  }

  expect_failures = [var.tokens]
}

run "refuses_a_challenge_good_for_more_than_three_days" {
  command = plan

  variables {
    tokens = { challenge_seconds = 259201 }
  }

  expect_failures = [var.tokens]
}

run "refuses_a_challenge_good_for_a_fraction_of_a_second" {
  command = plan

  variables {
    tokens = { challenge_seconds = 300.5 }
  }

  expect_failures = [var.tokens]
}

run "refuses_a_token_domain_that_is_an_address" {
  command = plan

  variables {
    tokens = { domains = ["https://example.com"] }
  }

  expect_failures = [var.tokens]
}

run "takes_the_shortest_and_the_longest_that_aws_takes_for_tokens" {
  command = plan

  variables {
    tokens = { captcha_seconds = 60, challenge_seconds = 259200 }
  }

  assert {
    condition = (
      aws_wafv2_web_acl.this.captcha_config[0].immunity_time_property[0].immunity_time == 60 &&
      aws_wafv2_web_acl.this.challenge_config[0].immunity_time_property[0].immunity_time == 259200
    )
    error_message = "The limits of the times must be accepted."
  }
}
