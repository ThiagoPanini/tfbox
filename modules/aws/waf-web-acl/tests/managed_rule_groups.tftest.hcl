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

run "turns_on_each_group_by_its_short_name_at_its_priority" {
  command = plan

  variables {
    managed_rule_groups = {
      anti_ddos = {}, anonymous_ip = {}, sql = {}, linux = {}, unix = {}, windows = {}, php = {}, wordpress = {}, admin = {}, bot_control = {}
    }
  }

  assert {
    condition = jsonencode({ for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name => "${rule.Priority} ${rule.Statement.ManagedRuleGroupStatement.VendorName} ${rule.Statement.ManagedRuleGroupStatement.Name}" if startswith(rule.Name, "managed-") }) == jsonencode({
      managed-anti_ddos     = "1000 AWS AWSManagedRulesAntiDDoSRuleSet"
      managed-ip_reputation = "3000 AWS AWSManagedRulesAmazonIpReputationList"
      managed-anonymous_ip  = "3010 AWS AWSManagedRulesAnonymousIpList"
      managed-common        = "3020 AWS AWSManagedRulesCommonRuleSet"
      managed-bad_inputs    = "3030 AWS AWSManagedRulesKnownBadInputsRuleSet"
      managed-sql           = "3040 AWS AWSManagedRulesSQLiRuleSet"
      managed-linux         = "3050 AWS AWSManagedRulesLinuxRuleSet"
      managed-unix          = "3060 AWS AWSManagedRulesUnixRuleSet"
      managed-windows       = "3070 AWS AWSManagedRulesWindowsRuleSet"
      managed-php           = "3080 AWS AWSManagedRulesPHPRuleSet"
      managed-wordpress     = "3090 AWS AWSManagedRulesWordPressRuleSet"
      managed-admin         = "3100 AWS AWSManagedRulesAdminProtectionRuleSet"
      managed-bot_control   = "4000 AWS AWSManagedRulesBotControlRuleSet"
    })
    error_message = "Each short name must turn on its group of AWS at its priority."
  }
}

run "turns_off_a_free_group_by_its_name" {
  command = plan

  variables {
    managed_rule_groups = { common = { enabled = false } }
  }

  assert {
    condition     = sort([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name]) == tolist(["managed-bad_inputs", "managed-ip_reputation", "rate-limit-default"])
    error_message = "enabled = false must take out only the group that has it."
  }
}

run "writes_the_configuration_that_anti_ddos_and_bot_control_need" {
  command = plan

  variables {
    managed_rule_groups = { anti_ddos = {}, bot_control = {} }
  }

  assert {
    condition = jsonencode({ for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name => rule.Statement.ManagedRuleGroupStatement.ManagedRuleGroupConfigs if contains(["managed-anti_ddos", "managed-bot_control"], rule.Name) }) == jsonencode({
      managed-anti_ddos = [{ AWSManagedRulesAntiDDoSRuleSet = {
        ClientSideActionConfig = { Challenge = {
          UsageOfAction               = "ENABLED"
          Sensitivity                 = "HIGH"
          ExemptUriRegularExpressions = [{ RegexString = "\\/api(\\/|$)|\\.(acc|avi|css|gif|jpe?g|js|mp[34]|ogg|otf|pdf|png|tiff?|ttf|webm|webp|woff2?)$" }]
        } }
        SensitivityToBlock = "LOW"
      } }]
      managed-bot_control = [{ AWSManagedRulesBotControlRuleSet = { InspectionLevel = "COMMON" } }]
    })
    error_message = "The two groups need a configuration, which the module writes without one of the caller."
  }
}

# The group of another vendor is out of the real apply for cost: it takes a paid subscription in AWS Marketplace.
run "adds_a_group_by_its_name_with_what_the_caller_says" {
  command = plan

  variables {
    managed_rule_groups = {
      sql = {
        version      = "Version_2.7"
        when         = { paths = ["/api/*"] }
        unless       = { paths = ["/api/health"] }
        rule_actions = { SQLi_BODY = "count" }
      }
      bot_control = { config = "{\"AWSManagedRulesBotControlRuleSet\":{\"InspectionLevel\":\"TARGETED\"}}" }
      login       = { name = "AWSManagedRulesATPRuleSet", config = "{\"AWSManagedRulesATPRuleSet\":{\"LoginPath\":\"/login\"}}" }
      partner     = { name = "SomeRuleGroup", vendor_name = "Vendor" }
    }
  }

  override_data {
    target = data.aws_wafv2_managed_rule_group.this["sql"]
    values = {
      label_namespace  = null
      available_labels = [{ name = "awswaf:managed:aws:sql-database:SQLi_Body" }]
      rules            = [{ name = "SQLi_BODY", action = [{ allow = [], block = [{ custom_response = [] }], captcha = [], challenge = [], count = [] }] }]
    }
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if rule.Name == "managed-sql"])) == jsonencode({
      ManagedRuleGroupStatement = {
        VendorName = "AWS"
        Name       = "AWSManagedRulesSQLiRuleSet"
        Version    = "Version_2.7"
        ScopeDownStatement = { AndStatement = { Statements = [
          { ByteMatchStatement = { FieldToMatch = { UriPath = {} }, PositionalConstraint = "STARTS_WITH", SearchString = "/api/", TextTransformations = [{ Priority = 0, Type = "URL_DECODE" }, { Priority = 1, Type = "NORMALIZE_PATH" }] } },
          { NotStatement = { Statement = { ByteMatchStatement = { FieldToMatch = { UriPath = {} }, PositionalConstraint = "EXACTLY", SearchString = "/api/health", TextTransformations = [{ Priority = 0, Type = "URL_DECODE" }, { Priority = 1, Type = "NORMALIZE_PATH" }] } } } },
        ] } }
        RuleActionOverrides = [{ Name = "SQLi_BODY", ActionToUse = { Count = {} } }]
      }
    })
    error_message = "A group must take its version, its conditions and the actions of its rules."
  }

  assert {
    condition = jsonencode({ for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name => "${rule.Priority} ${rule.Statement.ManagedRuleGroupStatement.VendorName} ${rule.Statement.ManagedRuleGroupStatement.Name}" if contains(["managed-login", "managed-partner"], rule.Name) }) == jsonencode({
      managed-login   = "3501 AWS AWSManagedRulesATPRuleSet"
      managed-partner = "3502 Vendor SomeRuleGroup"
    })
    error_message = "A group by its name goes after the ones with a short name."
  }

  assert {
    condition = jsonencode({ for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name => rule.Statement.ManagedRuleGroupStatement.ManagedRuleGroupConfigs if contains(["managed-bot_control", "managed-login"], rule.Name) }) == jsonencode({
      managed-bot_control = [{ AWSManagedRulesBotControlRuleSet = { InspectionLevel = "TARGETED" } }]
      managed-login       = [{ AWSManagedRulesATPRuleSet = { LoginPath = "/login" } }]
    })
    error_message = "The configuration of the caller must go in the place of the one of the module."
  }
}

# The configuration of the module and the one of the caller have different shapes: neither may change the other.
run "keeps_the_types_of_the_configuration_of_the_caller" {
  command = plan

  variables {
    managed_rule_groups = { bot_control = { config = "{\"AWSManagedRulesBotControlRuleSet\":{\"InspectionLevel\":\"TARGETED\",\"EnableMachineLearning\":false}}" } }
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement.ManagedRuleGroupStatement.ManagedRuleGroupConfigs if rule.Name == "managed-bot_control"])) == jsonencode([
      { AWSManagedRulesBotControlRuleSet = { InspectionLevel = "TARGETED", EnableMachineLearning = false } },
    ])
    error_message = "A boolean of the configuration of the caller must reach AWS as a boolean."
  }
}

run "takes_a_configuration_of_anti_ddos_that_turns_the_challenge_off" {
  command = plan

  variables {
    managed_rule_groups = { anti_ddos = { config = "{\"AWSManagedRulesAntiDDoSRuleSet\":{\"ClientSideActionConfig\":{\"Challenge\":{\"UsageOfAction\":\"DISABLED\"}},\"SensitivityToBlock\":\"MEDIUM\"}}" } }
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement.ManagedRuleGroupStatement.ManagedRuleGroupConfigs if rule.Name == "managed-anti_ddos"])) == jsonencode([
      { AWSManagedRulesAntiDDoSRuleSet = { ClientSideActionConfig = { Challenge = { UsageOfAction = "DISABLED" } }, SensitivityToBlock = "MEDIUM" } },
    ])
    error_message = "The configuration of the caller must go as it is, without what the one of the module has."
  }
}

run "takes_a_configuration_of_anti_ddos_without_a_sensitivity_to_block" {
  command = plan

  variables {
    managed_rule_groups = { anti_ddos = { config = "{\"AWSManagedRulesAntiDDoSRuleSet\":{\"ClientSideActionConfig\":{\"Challenge\":{\"UsageOfAction\":\"ENABLED\",\"ExemptUriRegularExpressions\":[{\"RegexString\":\"^example$\"}]}}}}" } }
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement.ManagedRuleGroupStatement.ManagedRuleGroupConfigs if rule.Name == "managed-anti_ddos"])) == jsonencode([
      { AWSManagedRulesAntiDDoSRuleSet = { ClientSideActionConfig = { Challenge = { UsageOfAction = "ENABLED", ExemptUriRegularExpressions = [{ RegexString = "^example$" }] } } } },
    ])
    error_message = "The configuration of the caller must go as it is, without what the one of the module has."
  }
}

run "refuses_the_action_of_a_rule_that_the_group_does_not_have" {
  command = plan

  variables {
    managed_rule_groups = { common = { rule_actions = { SizeRestriction_BODY = "count" } } }
  }

  expect_failures = [aws_wafv2_web_acl.this]
}

run "refuses_a_group_key_with_other_characters" {
  command = plan

  variables {
    managed_rule_groups = { "my group" = { name = "SomeRuleGroup" } }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_a_group_key_that_ends_like_a_list_of_addresses" {
  command = plan

  variables {
    managed_rule_groups = { "login-unless" = { name = "SomeRuleGroup" } }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_an_unknown_group_without_its_name" {
  command = plan

  variables {
    managed_rule_groups = { sqli = {} }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_an_unknown_group_with_an_empty_name" {
  command = plan

  variables {
    managed_rule_groups = { sqli = { name = "" } }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_a_name_on_a_short_name" {
  command = plan

  variables {
    managed_rule_groups = { sql = { name = "AWSManagedRulesSQLiRuleSet" } }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_a_vendor_on_a_short_name" {
  command = plan

  variables {
    managed_rule_groups = { sql = { vendor_name = "Vendor" } }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_an_action_that_aws_does_not_have" {
  command = plan

  variables {
    managed_rule_groups = { common = { rule_actions = { SizeRestrictions_BODY = "ignore" } } }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_a_version_that_aws_does_not_take" {
  command = plan

  variables {
    managed_rule_groups = { sql = { version = "Version 2.7" } }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_a_config_that_is_not_json" {
  command = plan

  variables {
    managed_rule_groups = { bot_control = { config = "TARGETED" } }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_a_config_that_is_a_list" {
  command = plan

  variables {
    managed_rule_groups = { bot_control = { config = "[{\"AWSManagedRulesBotControlRuleSet\":{}}]" } }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_a_key_that_is_not_a_condition_in_a_group" {
  command = plan

  variables {
    managed_rule_groups = { sql = { unless = { path = ["/a"] } } }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_a_value_that_aws_does_not_take_in_a_group" {
  command = plan

  variables {
    managed_rule_groups = { sql = { when = { paths = ["admin"] } } }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_an_address_that_is_not_one_in_a_group" {
  command = plan

  variables {
    managed_rule_groups = { sql = { unless = { ips = ["office"] } } }
  }

  expect_failures = [var.managed_rule_groups]
}

run "refuses_the_label_of_a_group_in_another_group" {
  command = plan

  variables {
    managed_rule_groups = { sql = { when = { labels = ["awswaf:managed:aws:bot-control:bot:verified"] } } }
  }

  expect_failures = [var.managed_rule_groups]
}
