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
    condition     = aws_route53_zone.this.enable_accelerated_recovery == false
    error_message = "The module must say that the accelerated recovery is off, or a change could not turn it off."
  }

  assert {
    condition     = aws_route53_zone.this.delegation_set_id == null
    error_message = "The name servers of the zone are picked by AWS by default."
  }

  assert {
    condition     = aws_route53_zone.this.force_destroy == false
    error_message = "AWS must be left to refuse the deletion of a zone that has records."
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

# Left out of the real apply because of the time: turning it on can take hours.
run "turns_on_the_accelerated_recovery" {
  command = plan

  variables {
    accelerated_recovery = true
  }

  assert {
    condition     = aws_route53_zone.this.enable_accelerated_recovery == true
    error_message = "The zone must have the accelerated recovery on."
  }
}

# From a variable of whoever calls that has no value: it must not leave the argument out.
run "takes_a_null_accelerated_recovery_as_off" {
  command = plan

  variables {
    accelerated_recovery = null
  }

  assert {
    condition     = aws_route53_zone.this.enable_accelerated_recovery == false
    error_message = "A null must turn the accelerated recovery off, as the default does."
  }
}

# Left out of the real apply because of the security boundary: the test role would have to create
# delegation sets, which IAM cannot confine to the test ones.
run "takes_the_name_servers_of_a_delegation_set" {
  command = plan

  variables {
    delegation_set_id = "N1PA6795SAM86S"
  }

  assert {
    condition     = aws_route53_zone.this.delegation_set_id == "N1PA6795SAM86S"
    error_message = "The zone must be created in the given delegation set."
  }
}

# The form that the API of Route 53 returns. The provider reads the ID back without the prefix, and
# every plan would then ask to create the zone again.
run "rejects_a_delegation_set_id_with_its_prefix" {
  command = plan

  variables {
    delegation_set_id = "/delegationset/N1PA6795SAM86S"
  }

  expect_failures = [var.delegation_set_id]
}

# Left out of the real apply: it only acts when Terraform deletes the zone, and the CI never runs
# terraform destroy, so a deletion by Terraform is not proven there (ADR-0001).
run "deletes_a_zone_with_records_when_asked_to" {
  command = plan

  variables {
    force_destroy = true
  }

  assert {
    condition     = aws_route53_zone.this.force_destroy == true
    error_message = "The zone must take force_destroy."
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
