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
