# A simulated plan has no value for what only the provider knows. The region that it gives to a resource that the module
# leaves without one is the mark of "the region of the provider".
mock_provider "aws" {
  override_during = plan

  mock_resource "aws_wafv2_web_acl" {
    defaults = { arn = "arn:aws:wafv2:us-east-1:123456789012:global/webacl/portal/00000000-0000-0000-0000-000000000000" }
  }
  mock_resource "aws_cloudwatch_log_group" {
    defaults = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:aws-waf-logs-portal" }
  }
  mock_resource "aws_wafv2_ip_set" {
    defaults = {
      region = "ca-central-1"
      arn    = "arn:aws:wafv2:us-east-1:123456789012:global/ipset/x/00000000-0000-0000-0000-000000000000"
    }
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

run "matches_paths_decoded_and_normalized_and_by_case" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { paths = ["/Admin/*", "*.php", "*/internal/*", "/health"] } }]
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if rule.Name == "x"])) == jsonencode({
      OrStatement = { Statements = [
        for match in [
          { text = "/Admin/", position = "STARTS_WITH" },
          { text = ".php", position = "ENDS_WITH" },
          { text = "/internal/", position = "CONTAINS" },
          { text = "/health", position = "EXACTLY" },
          ] : { ByteMatchStatement = {
            FieldToMatch         = { UriPath = {} }
            PositionalConstraint = match.position
            SearchString         = match.text
            TextTransformations  = [{ Priority = 0, Type = "URL_DECODE" }, { Priority = 1, Type = "NORMALIZE_PATH" }]
        } }
      ] }
    })
    error_message = "A path must be compared decoded, with the .. resolved, and by case."
  }
}

run "matches_methods_hosts_and_headers" {
  command = plan

  variables {
    rules = [
      { name = "method", action = "block", when = { methods = ["POST"] } },
      { name = "host", action = "block", when = { hosts = ["*.Example.com"] } },
      { name = "header", action = "block", when = { "header:User-Agent" = ["*Curl*"] } },
    ]
  }

  assert {
    condition = jsonencode([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if contains(["method", "host", "header"], rule.Name)]) == jsonencode([
      { ByteMatchStatement = {
        FieldToMatch         = { Method = {} }
        PositionalConstraint = "EXACTLY"
        SearchString         = "POST"
        TextTransformations  = [{ Priority = 0, Type = "NONE" }]
      } },
      { ByteMatchStatement = {
        FieldToMatch         = { SingleHeader = { Name = "host" } }
        PositionalConstraint = "ENDS_WITH"
        SearchString         = ".example.com"
        TextTransformations  = [{ Priority = 0, Type = "LOWERCASE" }]
      } },
      { ByteMatchStatement = {
        FieldToMatch         = { SingleHeader = { Name = "user-agent" } }
        PositionalConstraint = "CONTAINS"
        SearchString         = "curl"
        TextTransformations  = [{ Priority = 0, Type = "LOWERCASE" }]
      } },
    ])
    error_message = "A method is compared as written, and a host and a header without regard to case."
  }
}

run "matches_countries_fifty_at_a_time" {
  command = plan

  variables {
    rules = [
      { name = "one", action = "block", when = { countries = ["BR", "US"] } },
      { name = "many", action = "block", when = { countries = [for i in range(51) : element(["BR", "US"], i)] } },
    ]
  }

  assert {
    condition     = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if rule.Name == "one"])) == jsonencode({ GeoMatchStatement = { CountryCodes = ["BR", "US"] } })
    error_message = "Countries must go in one statement."
  }

  assert {
    condition = [
      for statement in one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement.OrStatement.Statements if rule.Name == "many"]) : length(statement.GeoMatchStatement.CountryCodes)
    ] == [50, 1]
    error_message = "AWS takes up to 50 countries in a statement."
  }
}

run "matches_networks_labels_and_lists_of_addresses" {
  command = plan

  variables {
    rules = [
      { name = "networks", action = "block", when = { asns = ["64496", "64497"] } },
      { name = "labels", action = "block", when = { labels = ["awswaf:clientip:network:category:vpn", "awswaf:clientip:network:category:"] } },
      { name = "lists", action = "block", when = { ip_set_arns = ["arn:aws:wafv2:us-east-1:123456789012:global/ipset/office/11111111-1111-1111-1111-111111111111"] } },
    ]
  }

  assert {
    condition = jsonencode([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if contains(["networks", "labels", "lists"], rule.Name)]) == jsonencode([
      { AsnMatchStatement = { AsnList = [64496, 64497] } },
      { OrStatement = { Statements = [
        { LabelMatchStatement = { Scope = "LABEL", Key = "awswaf:clientip:network:category:vpn" } },
        { LabelMatchStatement = { Scope = "NAMESPACE", Key = "awswaf:clientip:network:category:" } },
      ] } },
      { IPSetReferenceStatement = { ARN = "arn:aws:wafv2:us-east-1:123456789012:global/ipset/office/11111111-1111-1111-1111-111111111111" } },
    ])
    error_message = "A label that ends with a colon matches every label that starts like it, and an existing list goes by its ARN."
  }

  assert {
    condition     = length(aws_wafv2_ip_set.this) == 0
    error_message = "An existing list must not be created again."
  }
}

run "requires_every_condition_and_any_value_and_negates_unless" {
  command = plan

  variables {
    rules = [
      { name = "both", action = "block", when = { paths = ["/a", "/b"], methods = ["GET"] } },
      { name = "unless-one", action = "block", unless = { countries = ["BR"] } },
      { name = "unless-two", action = "block", when = { methods = ["GET"] }, unless = { countries = ["BR"], asns = ["64496"] } },
    ]
  }

  assert {
    condition = (
      jsonencode(keys(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if rule.Name == "both"]))) == jsonencode(["AndStatement"]) &&
      [for statement in one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement.AndStatement.Statements if rule.Name == "both"]) : keys(statement)[0]] == ["ByteMatchStatement", "OrStatement"]
    )
    error_message = "Every condition must match, each one with any of its values."
  }

  assert {
    condition     = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if rule.Name == "unless-one"])) == jsonencode({ NotStatement = { Statement = { GeoMatchStatement = { CountryCodes = ["BR"] } } } })
    error_message = "unless must be the same block, negated."
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if rule.Name == "unless-two"])) == jsonencode({
      AndStatement = { Statements = [
        { ByteMatchStatement = { FieldToMatch = { Method = {} }, PositionalConstraint = "EXACTLY", SearchString = "GET", TextTransformations = [{ Priority = 0, Type = "NONE" }] } },
        { NotStatement = { Statement = { AndStatement = { Statements = [
          { AsnMatchStatement = { AsnList = [64496] } },
          { GeoMatchStatement = { CountryCodes = ["BR"] } },
        ] } } } },
      ] }
    })
    error_message = "Every condition of unless must match for the rule to be left out."
  }
}

run "creates_the_two_lists_of_a_condition_of_addresses" {
  command = plan

  variables {
    rules = [
      { name = "office", action = "allow", when = { ips = ["198.51.100.7", "2001:DB8::1/48"] } },
      { name = "admin", action = "block", when = { paths = ["/admin/*"] }, unless = { ips = ["198.51.100.7/24"] } },
    ]
    tags = { team = "web" }
  }

  override_resource {
    override_during = plan
    target          = aws_wafv2_ip_set.this["office-ipv4"]
    values          = { arn = "arn:aws:wafv2:us-east-1:123456789012:global/ipset/portal-office-ipv4/1" }
  }

  override_resource {
    override_during = plan
    target          = aws_wafv2_ip_set.this["office-ipv6"]
    values          = { arn = "arn:aws:wafv2:us-east-1:123456789012:global/ipset/portal-office-ipv6/2" }
  }

  assert {
    condition = jsonencode({ for key, set in aws_wafv2_ip_set.this : key => "${set.name} ${set.ip_address_version} ${set.scope} ${set.region} ${join(",", set.addresses)}" }) == jsonencode({
      office-ipv4       = "portal-office-ipv4 IPV4 CLOUDFRONT us-east-1 198.51.100.7/32"
      office-ipv6       = "portal-office-ipv6 IPV6 CLOUDFRONT us-east-1 2001:db8::/48"
      admin-unless-ipv4 = "portal-admin-unless-ipv4 IPV4 CLOUDFRONT us-east-1 198.51.100.0/24"
      admin-unless-ipv6 = "portal-admin-unless-ipv6 IPV6 CLOUDFRONT us-east-1 "
    })
    error_message = "Each condition of addresses has an IPv4 and an IPv6 list, even if one is empty, with the addresses of their networks."
  }

  assert {
    condition     = alltrue([for set in aws_wafv2_ip_set.this : set.tags == tomap({ team = "web" })])
    error_message = "The lists must take the tags."
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if rule.Name == "office"])) == jsonencode({
      OrStatement = { Statements = [
        { IPSetReferenceStatement = { ARN = "arn:aws:wafv2:us-east-1:123456789012:global/ipset/portal-office-ipv4/1" } },
        { IPSetReferenceStatement = { ARN = "arn:aws:wafv2:us-east-1:123456789012:global/ipset/portal-office-ipv6/2" } },
      ] }
    })
    error_message = "A condition of addresses must match either of its lists."
  }
}

run "names_the_lists_after_the_rule_that_has_the_condition" {
  command = plan

  variables {
    rate_limits         = { login = { when = { ips = ["198.51.100.7"] } } }
    managed_rule_groups = { common = { unless = { ips = ["198.51.100.7"] } } }
    exceptions          = { uploads = { rules = ["SizeRestrictions_BODY"], when = { ips = ["198.51.100.7"] } } }
  }

  assert {
    condition = sort([for set in aws_wafv2_ip_set.this : set.name]) == tolist([
      "portal-exception-uploads-ipv4",
      "portal-exception-uploads-ipv6",
      "portal-managed-common-unless-ipv4",
      "portal-managed-common-unless-ipv6",
      "portal-rate-limit-login-ipv4",
      "portal-rate-limit-login-ipv6",
    ])
    error_message = "Every list must start with the name of the web ACL, and say which rule it is of."
  }
}

run "puts_the_lists_and_what_it_reads_in_us_east_1_for_cloudfront" {
  command = plan

  variables {
    exceptions = { uploads = { rules = ["SizeRestrictions_BODY"], when = { ips = ["198.51.100.7"] } } }
  }

  assert {
    condition = (
      alltrue([for set in aws_wafv2_ip_set.this : set.region == "us-east-1" && set.scope == "CLOUDFRONT"]) &&
      data.aws_wafv2_managed_rule_group.this["common"].region == "us-east-1" && data.aws_wafv2_managed_rule_group.this["common"].scope == "CLOUDFRONT"
    )
    error_message = "What belongs to a web ACL of CloudFront must be in us-east-1."
  }
}

run "puts_the_lists_and_what_it_reads_in_the_region_of_the_provider_for_a_regional_resource" {
  command = plan

  variables {
    scope      = "REGIONAL"
    exceptions = { uploads = { rules = ["SizeRestrictions_BODY"], when = { ips = ["198.51.100.7"] } } }
  }

  assert {
    condition = (
      alltrue([for set in aws_wafv2_ip_set.this : set.region == "ca-central-1" && set.scope == "REGIONAL"]) &&
      data.aws_wafv2_managed_rule_group.this["common"].region == "ca-central-1" && data.aws_wafv2_managed_rule_group.this["common"].scope == "REGIONAL"
    )
    error_message = "What belongs to a regional web ACL must be in the region of the provider."
  }
}

run "looks_at_the_address_of_the_header_behind_a_proxy" {
  command = plan

  variables {
    client_ip_header = "CF-Connecting-IP"
    rules = [{
      name   = "x"
      action = "block"
      when   = { asns = ["64496"], countries = ["BR"], ip_set_arns = ["arn:aws:wafv2:us-east-1:123456789012:global/ipset/office/1"] }
    }]
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if rule.Name == "rate-limit-default"])) == jsonencode({
      RateBasedStatement = { Limit = 2000, EvaluationWindowSec = 300, AggregateKeyType = "FORWARDED_IP", ForwardedIPConfig = { HeaderName = "CF-Connecting-IP", FallbackBehavior = "MATCH" } }
    })
    error_message = "A limit must count by the address of the header."
  }

  assert {
    condition = jsonencode(one([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Statement if rule.Name == "x"])) == jsonencode({
      AndStatement = { Statements = [
        { AsnMatchStatement = { AsnList = [64496], ForwardedIPConfig = { HeaderName = "CF-Connecting-IP", FallbackBehavior = "NO_MATCH" } } },
        { GeoMatchStatement = { CountryCodes = ["BR"], ForwardedIPConfig = { HeaderName = "CF-Connecting-IP", FallbackBehavior = "NO_MATCH" } } },
        { IPSetReferenceStatement = { ARN = "arn:aws:wafv2:us-east-1:123456789012:global/ipset/office/1", IPSetForwardedIPConfig = { HeaderName = "CF-Connecting-IP", FallbackBehavior = "NO_MATCH", Position = "FIRST" } } },
      ] }
    })
    error_message = "Networks, countries and lists must look at the address of the header."
  }
}

run "refuses_a_key_that_is_not_a_condition" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { path = ["/a"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_header_key_without_a_name" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { "header:" = ["a"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_header_name_over_64_characters" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { "header:${join("", [for i in range(65) : "a"])}" = ["a"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_condition_without_values" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { methods = [] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_condition_with_an_empty_value" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", unless = { methods = [""] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_path_that_starts_with_neither_a_slash_nor_a_star" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { paths = ["admin/*"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_path_with_a_query_string" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { paths = ["/search?q=1"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_star_in_the_middle_of_a_path" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { paths = ["/api/*/admin"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_star_alone_in_a_path" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { paths = ["*"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_two_stars_alone_in_a_path" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { paths = ["**"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_path_over_200_characters" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { paths = ["/${join("", [for i in range(200) : "a"])}"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_star_in_the_middle_of_a_host" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { hosts = ["www.*.com"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_star_alone_in_a_header" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { "header:Referer" = ["*"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_header_value_over_200_characters" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { "header:Referer" = [join("", [for i in range(201) : "a"])] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_method_in_lowercase" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { methods = ["post"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_star_in_a_method" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { methods = ["P*"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_country_that_is_not_two_uppercase_letters" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { countries = ["br"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_country_with_three_letters" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { countries = ["BRA"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_an_asn_that_is_not_a_number" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { asns = ["AS64496"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_an_asn_over_32_bits" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { asns = ["4294967296"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_more_than_100_asns" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { asns = [for i in range(101) : tostring(64496 + i)] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_an_address_that_is_not_one" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { ips = ["office.example.com"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_block_of_addresses_that_is_not_one" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { ips = ["10.0.0.0/33"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_every_address" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { ips = ["0.0.0.0/0"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_an_arn_that_is_not_of_a_list_of_addresses" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { ip_set_arns = ["arn:aws:wafv2:us-east-1:123456789012:global/regexpatternset/x/1"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_regional_list_in_a_web_acl_of_cloudfront" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { ip_set_arns = ["arn:aws:wafv2:us-east-1:123456789012:regional/ipset/office/1"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_list_of_cloudfront_in_a_regional_web_acl" {
  command = plan

  variables {
    scope = "REGIONAL"
    rules = [{ name = "x", action = "block", when = { ip_set_arns = ["arn:aws:wafv2:us-east-1:123456789012:global/ipset/office/1"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_a_label_with_characters_that_aws_does_not_take" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { labels = ["my label"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_the_label_of_a_group_before_the_group_runs" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", when = { labels = ["awswaf:managed:aws:bot-control:bot:verified"] } }]
  }

  expect_failures = [var.rules]
}

run "refuses_the_label_of_a_group_in_unless_before_the_group_runs" {
  command = plan

  variables {
    rules = [{ name = "x", action = "block", unless = { labels = ["awswaf:managed:token:accepted"] } }]
  }

  expect_failures = [var.rules]
}

run "takes_conditions_at_their_limits" {
  command = plan

  variables {
    scope = "REGIONAL"
    rules = [
      {
        name   = "x"
        action = "count"
        when = {
          paths                                              = ["/", "/*", "*/", "*.a", "*/a/*", "/${join("", [for i in range(199) : "a"])}*"]
          methods                                            = ["M-SEARCH"]
          hosts                                              = ["*?*"]
          "header:X-${join("", [for i in range(62) : "a"])}" = ["a?b", join("", [for i in range(200) : "a"])]
          asns                                               = concat(["0", "4294967295"], [for i in range(98) : tostring(i)])
          ips                                                = ["10.0.0.0/8", "::/1", "2001:db8::1"]
          ip_set_arns                                        = ["arn:aws:wafv2:ca-central-1:123456789012:regional/ipset/office/11111111-1111-1111-1111-111111111111"]
          labels                                             = ["awswaf:clientip:network:category:", "a_b-c"]
        }
      },
    ]
  }

  assert {
    condition     = length([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule if rule.Name == "x"]) == 1
    error_message = "What is at the limit must be accepted."
  }
}

run "takes_the_label_of_a_group_where_it_already_exists" {
  command = plan

  variables {
    managed_rule_groups = {
      bot_control = { when = { labels = ["awswaf:managed:aws:amazon-ip-list:AWSManagedIPReputationList"] } }
      partner     = { name = "SomeRuleGroup", vendor_name = "Vendor", unless = { labels = ["awswaf:managed:aws:bot-control:bot:verified"] } }
    }
    exceptions = { bots = { rules = ["SizeRestrictions_BODY"], when = { labels = ["awswaf:managed:aws:bot-control:bot:verified"] } } }
    rules      = [{ name = "x", action = "block", after_managed_rules = true, when = { labels = ["awswaf:managed:aws:bot-control:bot:category:ai"] } }]
  }

  assert {
    condition     = length([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule if contains(["x", "managed-bot_control", "managed-partner", "outside-exceptions"], rule.Name)]) == 4
    error_message = "A rule after the groups, bot_control, a group by its name and an exception read the labels of the groups."
  }
}

run "takes_fifty_references_to_lists_of_addresses" {
  command = plan

  variables {
    # Each condition of ips has two lists.
    rules = [for i in range(25) : { name = "r${i}", action = "count", when = { ips = ["198.51.100.7"] } }]
  }

  assert {
    condition     = length(aws_wafv2_ip_set.this) == 50
    error_message = "Fifty references must be accepted."
  }
}

run "refuses_more_than_fifty_lists_of_conditions_of_ips" {
  command = plan

  variables {
    rules = [for i in range(26) : { name = "r${i}", action = "count", when = { ips = ["198.51.100.7"] } }]
  }

  expect_failures = [aws_wafv2_web_acl.this]
}

run "refuses_more_than_fifty_lists_given_by_their_arns" {
  command = plan

  variables {
    rules = [
      { name = "a", action = "count", when = { ip_set_arns = [for i in range(26) : "arn:aws:wafv2:us-east-1:123456789012:global/ipset/a-${i}/1"] } },
      { name = "b", action = "count", unless = { ip_set_arns = [for i in range(25) : "arn:aws:wafv2:us-east-1:123456789012:global/ipset/b-${i}/1"] } },
    ]
  }

  expect_failures = [aws_wafv2_web_acl.this]
}

# The conditions of an exception are written once for each of its rules.
run "counts_the_lists_of_an_exception_once_for_each_of_its_rules" {
  command = plan

  variables {
    exceptions = {
      x = {
        rules = ["SizeRestrictions_BODY", "CrossSiteScripting_BODY"]
        when  = { ip_set_arns = [for i in range(26) : "arn:aws:wafv2:us-east-1:123456789012:global/ipset/a-${i}/1"] }
      }
    }
  }

  expect_failures = [aws_wafv2_web_acl.this]
}

run "counts_no_list_of_an_exception_of_a_group_that_only_counts" {
  command = plan

  variables {
    managed_rule_groups = { common = { count_only = true } }
    exceptions = {
      x = {
        rules = ["SizeRestrictions_BODY", "CrossSiteScripting_BODY"]
        when  = { ip_set_arns = [for i in range(26) : "arn:aws:wafv2:us-east-1:123456789012:global/ipset/a-${i}/1"] }
      }
    }
  }

  assert {
    condition     = !contains([for rule in jsondecode(aws_wafv2_web_acl.this.rule_json) : rule.Name], "outside-exceptions")
    error_message = "An exception of a group that only counts has no rule, so it refers to no list."
  }
}
