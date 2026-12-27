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

# AWS takes at most 10 tags on a zone.
run "rejects_more_than_10_tags" {
  command = plan

  variables {
    tags = { for index in range(11) : "tag${index}" => "value" }
  }

  expect_failures = [var.tags]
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
