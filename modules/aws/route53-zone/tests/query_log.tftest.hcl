mock_provider "aws" {}

variables {
  name = "example.com"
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
    condition     = aws_cloudwatch_log_group.queries[0].kms_key_id == null
    error_message = "Without a key of yours, CloudWatch Logs encrypts the log with its own."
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

# Left out of the real apply because of the security boundary: the test role never creates a key.
run "encrypts_the_log_with_the_given_key" {
  command = plan

  variables {
    query_log = { kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555" }
  }

  assert {
    condition = (
      aws_cloudwatch_log_group.queries[0].kms_key_id == "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555" &&
      aws_cloudwatch_log_group.queries[0].retention_in_days == 30
    )
    error_message = "The log group must be encrypted with the given key, and keep the default retention."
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

run "rejects_a_retention_that_cloudwatch_does_not_take" {
  command = plan

  variables {
    query_log = { retention_in_days = 2 }
  }

  expect_failures = [var.query_log]
}

# Route 53 only writes to a log group of us-east-1, which only takes a key of its region.
run "rejects_a_key_of_another_region" {
  command = plan

  variables {
    query_log = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" }
  }

  expect_failures = [var.query_log]
}

run "rejects_an_alias_of_a_key" {
  command = plan

  variables {
    query_log = { kms_key_arn = "arn:aws:kms:us-east-1:123456789012:alias/logs" }
  }

  expect_failures = [var.query_log]
}
