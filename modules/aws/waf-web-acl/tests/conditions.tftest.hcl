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
