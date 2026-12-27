mock_provider "aws" {}

variables {
  name = "example.com"
}

run "creates_a_public_zone_with_the_defaults" {
  command = plan

  assert {
    condition = (
      aws_route53_zone.this.name == "example.com" &&
      aws_route53_zone.this.comment == "Managed by Terraform" &&
      length(aws_route53_zone.this.tags) == 0
    )
    error_message = "The zone must have the given name, the default comment and no tags."
  }

  assert {
    condition     = length(aws_route53_record.this) == 0
    error_message = "No record is expected by default."
  }

  assert {
    condition = (
      length(aws_route53_query_log.this) == 0 &&
      length(aws_cloudwatch_log_group.queries) == 0 &&
      length(aws_cloudwatch_log_resource_policy.queries) == 0
    )
    error_message = "No log of the queries, nor its log group and permission, is expected by default."
  }
}

run "returns_what_the_delegation_and_other_configurations_need" {
  command = plan

  override_resource {
    target          = aws_route53_zone.this
    override_during = plan
    values = {
      zone_id      = "Z0000000000000EXAMPLE"
      arn          = "arn:aws:route53:::hostedzone/Z0000000000000EXAMPLE"
      name_servers = ["ns-1.awsdns-01.com", "ns-2.awsdns-02.net", "ns-3.awsdns-03.org", "ns-4.awsdns-04.co.uk"]
    }
  }

  assert {
    condition     = output.zone_id == "Z0000000000000EXAMPLE" && output.name == "example.com"
    error_message = "The module must return the ID and the name of the zone."
  }

  assert {
    condition     = output.arn == "arn:aws:route53:::hostedzone/Z0000000000000EXAMPLE"
    error_message = "The module must return the ARN of the zone."
  }

  assert {
    condition     = output.name_servers == tolist(["ns-1.awsdns-01.com", "ns-2.awsdns-02.net", "ns-3.awsdns-03.org", "ns-4.awsdns-04.co.uk"])
    error_message = "The module must return the name servers of the zone, for the delegation."
  }
}

run "takes_the_comment_and_the_tags_of_the_zone" {
  command = plan

  variables {
    comment = "Public zone of the portal"
    tags    = { team = "platform" }
  }

  assert {
    condition = (
      aws_route53_zone.this.comment == "Public zone of the portal" &&
      aws_route53_zone.this.tags == tomap({ team = "platform" })
    )
    error_message = "The zone must have the given comment and tags."
  }
}

run "creates_each_record_of_the_map_with_a_ttl_of_300_by_default" {
  command = plan

  variables {
    records = {
      www  = { name = "www.example.com", type = "A", values = ["192.0.2.10", "192.0.2.11"] }
      mail = { name = "example.com", type = "MX", values = ["10 mail.example.com"] }
      ftp  = { name = "ftp.example.com", type = "CNAME", values = ["www.example.com"] }
    }
  }

  override_resource {
    target          = aws_route53_zone.this
    override_during = plan
    values          = { zone_id = "Z0000000000000EXAMPLE" }
  }

  assert {
    condition = (
      length(aws_route53_record.this) == 3 &&
      aws_route53_record.this["www"].zone_id == "Z0000000000000EXAMPLE" &&
      aws_route53_record.this["www"].name == "www.example.com" &&
      aws_route53_record.this["www"].type == "A" &&
      aws_route53_record.this["www"].records == toset(["192.0.2.10", "192.0.2.11"]) &&
      aws_route53_record.this["mail"].records == toset(["10 mail.example.com"]) &&
      aws_route53_record.this["ftp"].type == "CNAME"
    )
    error_message = "Each item must be a record of the zone, with its name, type and values."
  }

  assert {
    condition = (
      aws_route53_record.this["www"].ttl == 300 &&
      aws_route53_record.this["mail"].ttl == 300 &&
      length(aws_route53_record.this["www"].alias) == 0
    )
    error_message = "A record with values and no TTL must have a TTL of 300 and no alias."
  }
}

run "takes_the_given_ttl_even_zero" {
  command = plan

  variables {
    records = {
      apex = { name = "example.com", type = "A", values = ["192.0.2.10"], ttl = 172800 }
      www  = { name = "www.example.com", type = "A", values = ["192.0.2.10"], ttl = 0 }
    }
  }

  assert {
    condition     = aws_route53_record.this["apex"].ttl == 172800 && aws_route53_record.this["www"].ttl == 0
    error_message = "A record must have the given TTL, even 0, and not the default."
  }
}

# dns_name and zone_id have the names of the outputs of the load-balancer module.
run "creates_an_alias_record_without_a_ttl" {
  command = plan

  variables {
    records = {
      apex = {
        name  = "example.com"
        type  = "A"
        alias = { dns_name = "main-123456789.ca-central-1.elb.amazonaws.com", zone_id = "ZQSVJUPU6J1EY" }
      }
      www = {
        name = "www.example.com"
        type = "A"
        alias = {
          dns_name               = "main-123456789.ca-central-1.elb.amazonaws.com"
          zone_id                = "ZQSVJUPU6J1EY"
          evaluate_target_health = true
        }
      }
    }
  }

  assert {
    condition = (
      aws_route53_record.this["apex"].alias[0].name == "main-123456789.ca-central-1.elb.amazonaws.com" &&
      aws_route53_record.this["apex"].alias[0].zone_id == "ZQSVJUPU6J1EY" &&
      aws_route53_record.this["apex"].alias[0].evaluate_target_health == false &&
      aws_route53_record.this["www"].alias[0].evaluate_target_health == true
    )
    error_message = "An alias record must point to the target, without evaluating its health unless asked to."
  }

  assert {
    condition = (
      aws_route53_record.this["apex"].ttl == null &&
      aws_route53_record.this["apex"].records == null
    )
    error_message = "An alias record must have no TTL and no values."
  }
}

run "splits_each_long_txt_value_into_strings_of_255_characters" {
  command = plan

  variables {
    records = {
      dkim = {
        name = "mail._domainkey.example.com"
        type = "TXT"
        # 255 a, 255 b and 90 c: one value of 600 characters. And one of exactly 255.
        values = [
          "${join("", [for _ in range(255) : "a"])}${join("", [for _ in range(255) : "b"])}${join("", [for _ in range(90) : "c"])}",
          join("", [for _ in range(255) : "d"]),
        ]
      }
    }
  }

  assert {
    condition = aws_route53_record.this["dkim"].records == toset([
      "${join("", [for _ in range(255) : "a"])}\" \"${join("", [for _ in range(255) : "b"])}\" \"${join("", [for _ in range(90) : "c"])}",
      join("", [for _ in range(255) : "d"]),
    ])
    error_message = "Only a value over 255 characters must be split, into strings that the provider puts between quotes."
  }
}

# What the description of records warns of.
run "splits_a_txt_value_at_a_line_break" {
  command = plan

  variables {
    records = {
      note = { name = "example.com", type = "TXT", values = ["first line\nsecond line\n"] }
    }
  }

  assert {
    condition     = aws_route53_record.this["note"].records == toset(["first line\" \"second line"])
    error_message = "A line break ends a string, and is not sent."
  }
}

# The provider only quotes TXT values, and only those are limited to 255 characters per string.
run "leaves_the_values_of_other_types_as_written" {
  command = plan

  variables {
    records = {
      texts = { name = "example.com", type = "TXT", values = ["v=spf1 -all", "site-verification=abc"] }
      caa   = { name = "example.com", type = "CAA", values = ["0 issue \"amazon.com\""] }
      long  = { name = "long.example.com", type = "CNAME", values = [join("", [for _ in range(300) : "e"])] }
    }
  }

  assert {
    condition = (
      aws_route53_record.this["texts"].records == toset(["v=spf1 -all", "site-verification=abc"]) &&
      aws_route53_record.this["caa"].records == toset(["0 issue \"amazon.com\""]) &&
      aws_route53_record.this["long"].records == toset([join("", [for _ in range(300) : "e"])])
    )
    error_message = "A short TXT value and the values of other types must reach AWS as written."
  }
}

# The provider ignores the case and the trailing dot, which check:plans shows. ACM writes the dot
# in the name of a validation record.
run "passes_the_name_of_each_record_as_received" {
  command = plan

  variables {
    records = {
      dotted   = { name = "_abc123.example.com.", type = "CNAME", values = ["_def456.acm-validations.aws."] }
      wildcard = { name = "*.apps.example.com", type = "A", values = ["192.0.2.10"] }
    }
  }

  assert {
    condition = (
      aws_route53_record.this["dotted"].name == "_abc123.example.com." &&
      aws_route53_record.this["wildcard"].name == "*.apps.example.com"
    )
    error_message = "The module must not change the name of a record, nor add the zone to it."
  }
}

run "logs_the_queries_to_a_log_group_of_us_east_1" {
  command = plan

  variables {
    query_log = {}
  }

  override_resource {
    target          = aws_route53_zone.this
    override_during = plan
    values          = { zone_id = "Z0000000000000EXAMPLE" }
  }

  override_resource {
    target          = aws_cloudwatch_log_group.queries
    override_during = plan
    values          = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/route53/example.com" }
  }

  assert {
    condition = (
      aws_cloudwatch_log_group.queries[0].region == "us-east-1" &&
      aws_cloudwatch_log_group.queries[0].name == "/aws/route53/example.com" &&
      aws_cloudwatch_log_group.queries[0].retention_in_days == 30
    )
    error_message = "The log group must be in us-east-1, named after the zone, and keep the log for 30 days."
  }

  assert {
    condition = (
      aws_cloudwatch_log_resource_policy.queries[0].region == "us-east-1" &&
      aws_cloudwatch_log_resource_policy.queries[0].resource_arn == "arn:aws:logs:us-east-1:123456789012:log-group:/aws/route53/example.com"
    )
    error_message = "The permission must be in us-east-1 and attached to the log group, not to the account."
  }

  # It names no zone, so that it does not wait for the zone to exist. The account comes from the ARN.
  assert {
    condition = jsondecode(aws_cloudwatch_log_resource_policy.queries[0].policy_document) == {
      Version = "2012-10-17"
      Statement = [{
        Effect    = "Allow"
        Principal = { Service = "route53.amazonaws.com" }
        Action    = ["logs:CreateLogStream", "logs:PutLogEvents"]
        Resource  = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/route53/example.com:*"
        Condition = { StringEquals = { "aws:SourceAccount" = "123456789012" } }
      }]
    }
    error_message = "Only Route 53, on behalf of the same account, may write to the log group."
  }

  assert {
    condition = (
      aws_route53_query_log.this[0].zone_id == "Z0000000000000EXAMPLE" &&
      aws_route53_query_log.this[0].cloudwatch_log_group_arn == "arn:aws:logs:us-east-1:123456789012:log-group:/aws/route53/example.com"
    )
    error_message = "The zone must log its queries to the log group."
  }
}

run "keeps_the_log_for_the_given_time" {
  command = plan

  variables {
    query_log = { retention_in_days = 7 }
  }

  assert {
    condition     = aws_cloudwatch_log_group.queries[0].retention_in_days == 7
    error_message = "The log group must keep the log for the given time."
  }
}

# CloudWatch never expires a log group without a retention, which the provider writes as 0.
run "keeps_the_log_forever_only_when_asked_to" {
  command = plan

  variables {
    query_log = { retention_in_days = 0 }
  }

  assert {
    condition     = aws_cloudwatch_log_group.queries[0].retention_in_days == 0
    error_message = "A retention of 0 must reach the log group."
  }
}

run "tags_the_zone_and_the_log_group_of_the_queries" {
  command = plan

  variables {
    query_log = {}
    tags      = { team = "platform" }
  }

  assert {
    condition = (
      aws_route53_zone.this.tags == tomap({ team = "platform" }) &&
      aws_cloudwatch_log_group.queries[0].tags == tomap({ team = "platform" })
    )
    error_message = "The zone and the log group must have the given tags."
  }
}

# The complete example takes the target of its alias from a bucket, and the name servers of the
# delegation from another call of the module. Both are only known at the apply.
run "accepts_what_is_only_known_at_the_apply" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix = "tfbox-test-12345-1-rz-"
  }

  assert {
    condition     = output.name == "tfbox-test-12345-1-rz-complete.test"
    error_message = "An alias target and values that are only known at the apply must not prevent the plan."
  }
}

run "takes_a_subdomain_and_a_name_in_punycode" {
  command = plan

  variables {
    name = "_vpn.shop.xn--caf-dma.com.br"
  }

  assert {
    condition     = output.name == "_vpn.shop.xn--caf-dma.com.br"
    error_message = "A subdomain, with underscores and punycode in its labels, is a name of a zone."
  }
}

run "rejects_a_name_of_a_single_label" {
  command = plan

  variables {
    name = "com"
  }

  expect_failures = [var.name]
}

run "rejects_a_name_with_capitals" {
  command = plan

  variables {
    name = "Example.com"
  }

  expect_failures = [var.name]
}

run "rejects_a_name_with_a_trailing_dot" {
  command = plan

  variables {
    name = "example.com."
  }

  expect_failures = [var.name]
}

run "rejects_a_name_over_255_characters" {
  command = plan

  # Four labels of 63 characters and com: 259 characters.
  variables {
    name = "${join(".", [for _ in range(4) : join("", [for _ in range(63) : "a"])])}.com"
  }

  expect_failures = [var.name]
}

run "rejects_a_record_with_values_and_an_alias" {
  command = plan

  variables {
    records = {
      apex = {
        name   = "example.com"
        type   = "A"
        values = ["192.0.2.10"]
        alias  = { dns_name = "main.example.net", zone_id = "ZQSVJUPU6J1EY" }
      }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_record_with_neither_values_nor_an_alias" {
  command = plan

  variables {
    records = {
      www = { name = "www.example.com", type = "A" }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_ttl_in_an_alias" {
  command = plan

  variables {
    records = {
      apex = {
        name  = "example.com"
        type  = "A"
        ttl   = 300
        alias = { dns_name = "main.example.net", zone_id = "ZQSVJUPU6J1EY" }
      }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_negative_ttl" {
  command = plan

  variables {
    records = {
      www = { name = "www.example.com", type = "A", values = ["192.0.2.10"], ttl = -1 }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_fraction_of_a_ttl" {
  command = plan

  variables {
    records = {
      www = { name = "www.example.com", type = "A", values = ["192.0.2.10"], ttl = 1.5 }
    }
  }

  expect_failures = [var.records]
}

# The largest TTL that DNS takes is 2147483647.
run "rejects_a_ttl_over_the_largest_of_dns" {
  command = plan

  variables {
    records = {
      www = { name = "www.example.com", type = "A", values = ["192.0.2.10"], ttl = 2147483648 }
    }
  }

  expect_failures = [var.records]
}

# The provider would add the zone to the end of a name of another domain.
run "rejects_a_name_of_another_domain" {
  command = plan

  variables {
    records = {
      www = { name = "www.example.org", type = "A", values = ["192.0.2.10"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_an_at_sign_for_the_root" {
  command = plan

  variables {
    records = {
      apex = { name = "@", type = "A", values = ["192.0.2.10"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_name_relative_to_the_zone" {
  command = plan

  variables {
    records = {
      www = { name = "www", type = "A", values = ["192.0.2.10"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_name_that_only_ends_like_the_zone" {
  command = plan

  variables {
    records = {
      www = { name = "wwwexample.com", type = "A", values = ["192.0.2.10"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_space_in_a_name" {
  command = plan

  variables {
    records = {
      www = { name = "my site.example.com", type = "A", values = ["192.0.2.10"] }
    }
  }

  expect_failures = [var.records]
}

# A name with accents is written in punycode.
run "rejects_accents_in_a_name" {
  command = plan

  variables {
    records = {
      menu = { name = "café.example.com", type = "A", values = ["192.0.2.10"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_wildcard_that_is_not_the_first_label" {
  command = plan

  variables {
    records = {
      apps = { name = "www.*.example.com", type = "A", values = ["192.0.2.10"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_wildcard_that_is_only_part_of_a_label" {
  command = plan

  variables {
    records = {
      apps = { name = "app*.example.com", type = "A", values = ["192.0.2.10"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_wildcard_in_an_ns_record" {
  command = plan

  variables {
    records = {
      apps = { name = "*.apps.example.com", type = "NS", values = ["ns-1.awsdns-01.com"] }
    }
  }

  expect_failures = [var.records]
}

# From an output or a variable without a value.
run "rejects_a_record_without_a_name" {
  command = plan

  variables {
    records = {
      www = { name = null, type = "A", values = ["192.0.2.10"] }
    }
  }

  expect_failures = [var.records]
}

# The provider ignores the case and the trailing dot, so these two are one record.
run "rejects_a_name_and_type_in_two_items" {
  command = plan

  variables {
    records = {
      spf  = { name = "example.com", type = "TXT", values = ["v=spf1 -all"] }
      site = { name = "Example.com.", type = "TXT", values = ["site-verification=abc"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_cname_at_the_root" {
  command = plan

  variables {
    records = {
      apex = { name = "Example.com.", type = "CNAME", values = ["main.example.net"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_cname_beside_a_record_of_another_type" {
  command = plan

  variables {
    records = {
      site = { name = "shop.example.com", type = "CNAME", values = ["main.example.net"] }
      text = { name = "Shop.example.com.", type = "TXT", values = ["site-verification=abc"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_cname_with_two_values" {
  command = plan

  variables {
    records = {
      ftp = { name = "ftp.example.com", type = "CNAME", values = ["a.example.net", "b.example.net"] }
    }
  }

  expect_failures = [var.records]
}

# AWS creates the NS and SOA records of the root with the zone.
run "rejects_the_ns_record_of_the_root" {
  command = plan

  variables {
    records = {
      apex = { name = "example.com", type = "NS", values = ["ns-1.awsdns-01.com"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_the_soa_record_of_the_root" {
  command = plan

  variables {
    records = {
      apex = { name = "Example.com.", type = "SOA", values = ["ns-1.awsdns-01.com. admin.example.com. 1 7200 900 1209600 86400"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_an_empty_list_of_values" {
  command = plan

  variables {
    records = {
      www = { name = "www.example.com", type = "A", values = [] }
    }
  }

  expect_failures = [var.records]
}

# From an output or a variable without a value.
run "rejects_a_null_value" {
  command = plan

  variables {
    records = {
      mail = { name = "example.com", type = "MX", values = ["10 mail.example.com", null] }
    }
  }

  expect_failures = [var.records]
}

# A value written as in the console of another DNS, already between quotes.
run "rejects_quotes_in_a_txt_value" {
  command = plan

  variables {
    records = {
      spf = { name = "example.com", type = "TXT", values = ["\"v=spf1 -all\""] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_txt_value_over_4000_characters" {
  command = plan

  variables {
    records = {
      # 4001 characters, from chunks of 4 because range() stops at 1024.
      long = { name = "example.com", type = "TXT", values = ["${join("", [for _ in range(1000) : "aaaa"])}a"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_an_a_record_with_an_ipv6_address" {
  command = plan

  variables {
    records = {
      www = { name = "www.example.com", type = "A", values = ["192.0.2.10", "2001:db8::1"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_an_a_record_with_a_name" {
  command = plan

  variables {
    records = {
      www = { name = "www.example.com", type = "A", values = ["main.example.net"] }
    }
  }

  expect_failures = [var.records]
}

run "rejects_an_aaaa_record_with_an_ipv4_address" {
  command = plan

  variables {
    records = {
      www = { name = "www.example.com", type = "AAAA", values = ["192.0.2.10"] }
    }
  }

  expect_failures = [var.records]
}

# Route 53 cannot evaluate the health of a CloudFront distribution, whose zone is the same for all.
run "rejects_evaluating_the_health_of_a_cloudfront_distribution" {
  command = plan

  variables {
    records = {
      apex = {
        name = "example.com"
        type = "A"
        alias = {
          dns_name               = "d111111abcdef8.cloudfront.net"
          zone_id                = "Z2FDTNDATAQYW2"
          evaluate_target_health = true
        }
      }
    }
  }

  expect_failures = [var.records]
}

run "rejects_a_retention_that_cloudwatch_does_not_take" {
  command = plan

  variables {
    query_log = { retention_in_days = 2 }
  }

  expect_failures = [var.query_log]
}

# AWS takes at most 10 tags on a zone.
run "rejects_more_than_10_tags" {
  command = plan

  variables {
    tags = { for index in range(11) : "tag${index}" => "value" }
  }

  expect_failures = [var.tags]
}

# What the checks of records and of tags must let through.
run "accepts_every_kind_of_valid_record" {
  command = plan

  variables {
    records = {
      root = {
        name  = "example.com"
        type  = "A"
        alias = { dns_name = "main-123456789.ca-central-1.elb.amazonaws.com", zone_id = "ZQSVJUPU6J1EY", evaluate_target_health = true }
      }
      root_ipv6 = {
        name  = "example.com"
        type  = "AAAA"
        alias = { dns_name = "d111111abcdef8.cloudfront.net", zone_id = "Z2FDTNDATAQYW2" }
      }
      mail = { name = "example.com", type = "MX", values = ["10 mail.example.com", "20 spare.example.com"] }
      # 4000 characters in the longest one.
      texts = { name = "example.com", type = "TXT", values = ["v=spf1 -all", join("", [for _ in range(1000) : "aaaa"])] }
      caa   = { name = "example.com", type = "CAA", values = ["0 issue \"amazon.com\""] }
      apps  = { name = "*.apps.example.com", type = "A", values = ["192.0.2.10"], ttl = 0 }
      ipv6  = { name = "v6.example.com", type = "AAAA", values = ["2001:db8::1", "::ffff:192.0.2.10"], ttl = 2147483647 }
      dmarc = { name = "_dmarc.example.com", type = "TXT", values = ["v=DMARC1; p=reject"] }
      srv   = { name = "_sip._tcp.example.com", type = "SRV", values = ["10 5 5060 sip.example.com"] }
      acm   = { name = "_abc123.example.com.", type = "CNAME", values = ["_def456.acm-validations.aws."] }
      docs  = { name = "Docs.Example.COM", type = "CNAME", values = ["example.github.io"] }
      child = { name = "child.example.com", type = "NS", values = ["ns-1.awsdns-01.com", "ns-2.awsdns-02.net"], ttl = 172800 }
    }
  }

  assert {
    condition     = length(aws_route53_record.this) == 12
    error_message = "Every item must be a record of the zone."
  }
}

run "takes_as_many_tags_as_a_zone_takes" {
  command = plan

  variables {
    tags = { for index in range(10) : "tag${index}" => "value" }
  }

  assert {
    condition     = length(aws_route53_zone.this.tags) == 10
    error_message = "The zone takes 10 tags."
  }
}
