mock_provider "aws" {}

# A simulated provider only makes these up in the apply, and the flow log and its role point to them.
override_resource {
  target          = aws_vpc.this
  override_during = plan
  values          = { id = "vpc-1", arn = "arn:aws:ec2:us-east-1:123456789012:vpc/vpc-1", owner_id = "123456789012" }
}

override_resource {
  target          = aws_cloudwatch_log_group.flow_log
  override_during = plan
  values          = { arn = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/vpc/apps" }
}

override_resource {
  target          = aws_iam_role.flow_log
  override_during = plan
  values          = { id = "apps-flow-log", arn = "arn:aws:iam::123456789012:role/apps-flow-log" }
}

variables {
  name               = "apps"
  cidr_block         = "10.0.0.0/16"
  availability_zones = ["us-east-1a", "us-east-1b"]
}

run "records_nothing_by_default" {
  command = plan

  assert {
    condition = (
      length(aws_flow_log.this) == 0 && length(aws_cloudwatch_log_group.flow_log) == 0
      && length(aws_iam_role.flow_log) == 0 && length(aws_iam_role_policy.flow_log) == 0
    )
    error_message = "There must be no flow log, and nothing made for one."
  }

  assert {
    condition     = output.log_group_name == null && output.log_group_arn == null
    error_message = "Without a flow log, there is no log group to name."
  }
}

run "records_every_connection_in_cloudwatch_for_30_days" {
  command = plan

  variables {
    flow_log = {}
  }

  assert {
    condition = (
      aws_flow_log.this[0].vpc_id == "vpc-1" && aws_flow_log.this[0].traffic_type == "ALL"
      && aws_flow_log.this[0].log_destination_type == "cloud-watch-logs"
      && aws_flow_log.this[0].log_destination == "arn:aws:logs:us-east-1:123456789012:log-group:/aws/vpc/apps"
      && aws_flow_log.this[0].iam_role_arn == "arn:aws:iam::123456789012:role/apps-flow-log"
      && aws_flow_log.this[0].tags == tomap({ Name = "apps" })
    )
    error_message = "The flow log must record every connection of the VPC in the log group of the module, with its role."
  }

  assert {
    condition = (
      aws_cloudwatch_log_group.flow_log[0].name == "/aws/vpc/apps" && aws_cloudwatch_log_group.flow_log[0].retention_in_days == 30
      && aws_cloudwatch_log_group.flow_log[0].kms_key_id == null
    )
    error_message = "The log group must be named after the VPC and expire in 30 days."
  }

  assert {
    condition     = aws_iam_role.flow_log[0].name == "apps-flow-log" && aws_iam_role.flow_log[0].permissions_boundary == null
    error_message = "The role must be named after the VPC."
  }

  assert {
    condition = (
      output.log_group_name == "/aws/vpc/apps"
      && output.log_group_arn == "arn:aws:logs:us-east-1:123456789012:log-group:/aws/vpc/apps"
    )
    error_message = "The name and the ARN of the log group must come out."
  }
}

run "trusts_only_the_flow_logs_of_the_account_of_the_vpc" {
  command = plan

  variables {
    flow_log = {}
  }

  assert {
    condition = jsondecode(aws_iam_role.flow_log[0].assume_role_policy) == {
      Version = "2012-10-17"
      Statement = [{
        Effect    = "Allow"
        Action    = "sts:AssumeRole"
        Principal = { Service = "vpc-flow-logs.amazonaws.com" }
        Condition = {
          StringEquals = { "aws:SourceAccount" = "123456789012" }
          ArnLike      = { "aws:SourceArn" = "arn:aws:ec2:us-east-1:123456789012:vpc-flow-log/*" }
        }
      }]
    }
    error_message = "Only the flow log service may assume the role, for a flow log of the account and region of the VPC."
  }
}

# Without logs:CreateLogGroup, with which a flow log still ending would create the deleted log group again,
# and one that never expires.
run "writes_only_in_the_log_group_of_the_module" {
  command = plan

  variables {
    flow_log = {}
  }

  assert {
    condition = aws_iam_role_policy.flow_log[0].name == "apps-flow-log" && aws_iam_role_policy.flow_log[0].role == "apps-flow-log" && jsondecode(aws_iam_role_policy.flow_log[0].policy) == {
      Version = "2012-10-17"
      Statement = [
        {
          Effect   = "Allow"
          Action   = ["logs:CreateLogStream", "logs:PutLogEvents"]
          Resource = "arn:aws:logs:us-east-1:123456789012:log-group:/aws/vpc/apps:*"
        },
        {
          Effect   = "Allow"
          Action   = ["logs:DescribeLogGroups", "logs:DescribeLogStreams"]
          Resource = "*"
        },
      ]
    }
    error_message = "The role must only write in the log group of the module, and must not create log groups."
  }
}

run "takes_a_traffic_type_a_retention_and_a_permissions_boundary" {
  command = plan

  variables {
    flow_log = {
      traffic_type             = "ACCEPT"
      retention_in_days        = 7
      permissions_boundary_arn = "arn:aws:iam::123456789012:policy/boundary"
    }
  }

  assert {
    condition = (
      aws_flow_log.this[0].traffic_type == "ACCEPT" && aws_cloudwatch_log_group.flow_log[0].retention_in_days == 7
      && aws_iam_role.flow_log[0].permissions_boundary == "arn:aws:iam::123456789012:policy/boundary"
    )
    error_message = "The traffic type, the retention and the permissions boundary must be the given ones."
  }
}

run "keeps_the_log_forever_when_asked" {
  command = plan

  variables {
    flow_log = { retention_in_days = 0 }
  }

  assert {
    condition     = aws_cloudwatch_log_group.flow_log[0].retention_in_days == 0
    error_message = "0 must keep the log forever, and not become the default."
  }
}

# Left out of the real apply: security boundary, since the test role creates no KMS key.
run "encrypts_the_log_group_with_a_key_of_yours" {
  command = plan

  variables {
    flow_log = { kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555" }
  }

  assert {
    condition     = aws_cloudwatch_log_group.flow_log[0].kms_key_id == "arn:aws:kms:us-east-1:123456789012:key/11111111-2222-3333-4444-555555555555"
    error_message = "The log group must be encrypted with the given key."
  }
}

run "records_in_a_bucket_with_no_role" {
  command = plan

  variables {
    flow_log = { traffic_type = "REJECT", s3 = { bucket_arn = "arn:aws:s3:::logs", prefix = "network/apps" } }
  }

  assert {
    condition = (
      aws_flow_log.this[0].log_destination_type == "s3" && aws_flow_log.this[0].log_destination == "arn:aws:s3:::logs/network/apps"
      && aws_flow_log.this[0].traffic_type == "REJECT" && aws_flow_log.this[0].iam_role_arn == null
    )
    error_message = "The flow log must go to the folder of the bucket, with no role."
  }

  assert {
    condition = (
      length(aws_cloudwatch_log_group.flow_log) == 0 && length(aws_iam_role.flow_log) == 0 && length(aws_iam_role_policy.flow_log) == 0
      && output.log_group_name == null && output.log_group_arn == null
    )
    error_message = "With a bucket, the module must create no log group, no role and no policy."
  }
}

run "records_at_the_root_of_a_bucket" {
  command = plan

  variables {
    flow_log = { s3 = { bucket_arn = "arn:aws:s3:::logs" } }
  }

  assert {
    condition     = aws_flow_log.this[0].log_destination == "arn:aws:s3:::logs"
    error_message = "Without a prefix, the destination must be the bucket itself."
  }
}

# Only the flow log takes the Name tag, because the log group and the role have a name of their own.
run "passes_the_tags_to_the_flow_log_and_to_what_it_needs" {
  command = plan

  variables {
    flow_log = {}
    tags     = { team = "payments", Name = "ignored" }
  }

  assert {
    condition = (
      aws_flow_log.this[0].tags == tomap({ Name = "apps", team = "payments" })
      && aws_cloudwatch_log_group.flow_log[0].tags == tomap({ team = "payments" })
      && aws_iam_role.flow_log[0].tags == tomap({ team = "payments" })
    )
    error_message = "The given tags must be on everything, and the given Name tag on nothing."
  }
}

# The role is named <name>-flow-log, and IAM takes up to 64 characters.
run "takes_a_name_of_55_characters_with_the_log_in_cloudwatch" {
  command = plan

  variables {
    name     = "a234567890123456789012345678901234567890123456789012345"
    flow_log = {}
  }

  assert {
    condition     = length(aws_iam_role.flow_log[0].name) == 64
    error_message = "A name of 55 characters must give a role of 64."
  }
}

run "takes_a_longer_name_with_the_log_in_a_bucket" {
  command = plan

  variables {
    name     = "a234567890123456789012345678901234567890123456789012345678901234567890"
    flow_log = { s3 = { bucket_arn = "arn:aws:s3:::logs" } }
  }

  assert {
    condition     = length(aws_flow_log.this) == 1
    error_message = "With a bucket, there is no role to hold the name back."
  }
}

run "rejects_an_unknown_traffic_type" {
  command = plan

  variables {
    flow_log = { traffic_type = "all" }
  }

  expect_failures = [var.flow_log]
}

run "rejects_a_retention_that_cloudwatch_does_not_take" {
  command = plan

  variables {
    flow_log = { retention_in_days = 31 }
  }

  expect_failures = [var.flow_log]
}

run "rejects_the_arn_of_an_alias_as_a_key" {
  command = plan

  variables {
    flow_log = { kms_key_arn = "arn:aws:kms:us-east-1:123456789012:alias/logs" }
  }

  expect_failures = [var.flow_log]
}

run "rejects_a_boundary_that_is_not_a_policy" {
  command = plan

  variables {
    flow_log = { permissions_boundary_arn = "arn:aws:iam::123456789012:role/boundary" }
  }

  expect_failures = [var.flow_log]
}

run "rejects_a_folder_in_the_arn_of_the_bucket" {
  command = plan

  variables {
    flow_log = { s3 = { bucket_arn = "arn:aws:s3:::logs/network" } }
  }

  expect_failures = [var.flow_log]
}

run "rejects_a_prefix_that_starts_with_a_slash" {
  command = plan

  variables {
    flow_log = { s3 = { bucket_arn = "arn:aws:s3:::logs", prefix = "/network" } }
  }

  expect_failures = [var.flow_log]
}

run "rejects_a_prefix_that_ends_with_a_slash" {
  command = plan

  variables {
    flow_log = { s3 = { bucket_arn = "arn:aws:s3:::logs", prefix = "network/" } }
  }

  expect_failures = [var.flow_log]
}

run "rejects_the_folder_that_aws_reserves" {
  command = plan

  variables {
    flow_log = { s3 = { bucket_arn = "arn:aws:s3:::logs", prefix = "AWSLogs" } }
  }

  expect_failures = [var.flow_log]
}

run "rejects_the_folder_that_aws_reserves_inside_of_another" {
  command = plan

  variables {
    flow_log = { s3 = { bucket_arn = "arn:aws:s3:::logs", prefix = "network/AWSLogs" } }
  }

  expect_failures = [var.flow_log]
}

run "rejects_a_retention_with_a_bucket" {
  command = plan

  variables {
    flow_log = { retention_in_days = 7, s3 = { bucket_arn = "arn:aws:s3:::logs" } }
  }

  expect_failures = [var.flow_log]
}

run "rejects_a_key_with_a_bucket" {
  command = plan

  variables {
    flow_log = { kms_key_arn = "arn:aws:kms:us-east-1:123456789012:key/1", s3 = { bucket_arn = "arn:aws:s3:::logs" } }
  }

  expect_failures = [var.flow_log]
}

run "rejects_a_boundary_with_a_bucket" {
  command = plan

  variables {
    flow_log = { permissions_boundary_arn = "arn:aws:iam::123456789012:policy/boundary", s3 = { bucket_arn = "arn:aws:s3:::logs" } }
  }

  expect_failures = [var.flow_log]
}

run "rejects_a_name_too_long_for_the_role" {
  command = plan

  variables {
    name     = "a2345678901234567890123456789012345678901234567890123456"
    flow_log = {}
  }

  expect_failures = [var.flow_log]
}
