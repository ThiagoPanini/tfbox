# A simulated plan has no value for what only the provider knows. The region that it gives to a resource that the module
# leaves without one is the mark of "the region of the provider".
mock_provider "aws" {
  override_during = plan

  mock_resource "aws_wafv2_web_acl" {
    defaults = { arn = "arn:aws:wafv2:us-east-1:123456789012:global/webacl/portal/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      region = "ca-central-1"
      arn    = "arn:aws:logs:us-east-1:123456789012:log-group:aws-waf-logs-portal"
    }
  }
  mock_resource "aws_wafv2_web_acl_logging_configuration" {
    defaults = { region = "ca-central-1" }
  }
}

variables {
  name  = "portal"
  scope = "CLOUDFRONT"
}

# With CLOUDFRONT, the log is out of the real apply for being a security boundary: the test role delivers no log in
# us-east-1, where it would reach the log deliveries of the account.
run "keeps_a_log_of_what_was_stopped_for_30_days" {
  command = plan

  assert {
    condition = (
      aws_cloudwatch_log_group.this[0].name == "aws-waf-logs-portal" &&
      aws_cloudwatch_log_group.this[0].retention_in_days == 30 &&
      aws_cloudwatch_log_group.this[0].kms_key_id == null &&
      aws_cloudwatch_log_group.this[0].region == "us-east-1"
    )
    error_message = "The log group must have the prefix that AWS asks for, keep 30 days and be in the region of the web ACL."
  }

  assert {
    condition = (
      aws_wafv2_web_acl_logging_configuration.this[0].resource_arn == aws_wafv2_web_acl.this.arn &&
      aws_wafv2_web_acl_logging_configuration.this[0].log_destination_configs == toset([aws_cloudwatch_log_group.this[0].arn]) &&
      aws_wafv2_web_acl_logging_configuration.this[0].region == "us-east-1"
    )
    error_message = "The log of the web ACL must go to its log group."
  }

  assert {
    condition = (
      aws_wafv2_web_acl_logging_configuration.this[0].logging_filter[0].default_behavior == "DROP" &&
      one(aws_wafv2_web_acl_logging_configuration.this[0].logging_filter[0].filter).behavior == "KEEP" &&
      one(aws_wafv2_web_acl_logging_configuration.this[0].logging_filter[0].filter).requirement == "MEETS_ANY" &&
      toset([for condition in one(aws_wafv2_web_acl_logging_configuration.this[0].logging_filter[0].filter).condition : one(condition.action_condition).action]) == toset(["BLOCK", "CAPTCHA", "CHALLENGE", "COUNT"])
    )
    error_message = "Only what was blocked, counted or challenged must be logged."
  }
}

run "keeps_the_log_as_told" {
  command = plan

  variables {
    scope = "REGIONAL"
    logs  = { retention_in_days = 7, all_requests = true }
    tags  = { team = "web" }
  }

  assert {
    condition = (
      aws_cloudwatch_log_group.this[0].retention_in_days == 7 &&
      aws_cloudwatch_log_group.this[0].region == "ca-central-1" &&
      aws_wafv2_web_acl_logging_configuration.this[0].region == "ca-central-1"
    )
    error_message = "The log group must keep what it is told, in the region of the web ACL."
  }

  assert {
    condition     = length(aws_wafv2_web_acl_logging_configuration.this[0].logging_filter) == 0
    error_message = "all_requests must take the filter away."
  }

  assert {
    condition     = aws_wafv2_web_acl.this.tags == tomap({ team = "web" }) && aws_cloudwatch_log_group.this[0].tags == tomap({ team = "web" })
    error_message = "The tags must go to the web ACL and to its log group."
  }
}

# Out of the real apply for being a security boundary: the test role creates no KMS key.
run "encrypts_the_log_with_the_key_of_the_caller" {
  command = plan

  variables {
    scope = "REGIONAL"
    logs  = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/00000000-0000-0000-0000-000000000000" }
  }

  assert {
    condition     = aws_cloudwatch_log_group.this[0].kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/00000000-0000-0000-0000-000000000000"
    error_message = "The log group must be encrypted with the given key."
  }
}

run "has_no_log_when_logs_are_off" {
  command = plan

  variables {
    logs = { enabled = false }
  }

  assert {
    condition     = length(aws_cloudwatch_log_group.this) == 0 && length(aws_wafv2_web_acl_logging_configuration.this) == 0
    error_message = "enabled = false must create no log."
  }

  assert {
    condition     = output.log_group_name == null && output.log_group_arn == null
    error_message = "The log outputs must be null without a log."
  }
}

run "masks_cookies_tokens_and_query_strings_by_default" {
  command = plan

  assert {
    condition = [
      for protection in aws_wafv2_web_acl.this.data_protection_config[0].data_protection :
      "${protection.action} ${protection.field[0].field_type} ${protection.field[0].field_keys == null ? "" : join(",", protection.field[0].field_keys)}"
    ] == ["SUBSTITUTION SINGLE_HEADER authorization", "SUBSTITUTION SINGLE_HEADER cookie", "SUBSTITUTION QUERY_STRING "]
    error_message = "The log and the samples must hide the query string, the cookies and the Authorization header."
  }
}

run "masks_the_headers_it_is_told_in_lowercase" {
  command = plan

  variables {
    data_protection = { headers = ["X-Api-Key"], query_string = false }
  }

  assert {
    condition = [
      for protection in aws_wafv2_web_acl.this.data_protection_config[0].data_protection :
      "${protection.field[0].field_type} ${protection.field[0].field_keys == null ? "" : join(",", protection.field[0].field_keys)}"
    ] == ["SINGLE_HEADER x-api-key"]
    error_message = "Only the given headers must be masked."
  }
}

run "masks_nothing_when_told_to" {
  command = plan

  variables {
    data_protection = { enabled = false }
  }

  assert {
    condition     = length(aws_wafv2_web_acl.this.data_protection_config) == 0
    error_message = "enabled = false must take the mask away."
  }
}

run "refuses_a_retention_that_cloudwatch_does_not_take" {
  command = plan

  variables {
    logs = { retention_in_days = 31 }
  }

  expect_failures = [var.logs]
}

run "refuses_a_kms_alias" {
  command = plan

  variables {
    scope = "REGIONAL"
    logs  = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:alias/logs" }
  }

  expect_failures = [var.logs]
}

run "refuses_a_key_outside_us_east_1_for_cloudfront" {
  command = plan

  variables {
    logs = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/00000000-0000-0000-0000-000000000000" }
  }

  expect_failures = [var.logs]
}

run "refuses_a_mask_with_nothing_to_hide" {
  command = plan

  variables {
    data_protection = { headers = [], query_string = false }
  }

  expect_failures = [var.data_protection]
}

run "refuses_a_mask_of_more_than_25_headers" {
  command = plan

  variables {
    data_protection = { headers = [for i in range(26) : "x-secret-${i}"] }
  }

  expect_failures = [var.data_protection]
}

run "keeps_the_log_forever_when_told" {
  command = plan

  variables {
    logs = { retention_in_days = 0 }
  }

  assert {
    condition     = aws_cloudwatch_log_group.this[0].retention_in_days == 0
    error_message = "0 must keep the log forever."
  }
}

run "masks_the_query_string_alone" {
  command = plan

  variables {
    data_protection = { headers = [] }
  }

  assert {
    condition     = [for protection in aws_wafv2_web_acl.this.data_protection_config[0].data_protection : protection.field[0].field_type] == ["QUERY_STRING"]
    error_message = "Without headers, only the query string must be masked."
  }
}

run "takes_nothing_to_hide_with_the_mask_off" {
  command = plan

  variables {
    data_protection = { enabled = false, headers = [], query_string = false }
  }

  assert {
    condition     = length(aws_wafv2_web_acl.this.data_protection_config) == 0
    error_message = "With the mask off, nothing is asked for."
  }
}
