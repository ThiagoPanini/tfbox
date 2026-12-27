# The policy names the bucket, and a plan does not know its ARN yet.
mock_provider "aws" {
  mock_resource "aws_s3_bucket" {
    defaults        = { arn = "arn:aws:s3:::logs" }
    override_during = plan
  }

  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
}

variables {
  name = "logs"
}

run "lets_no_service_write_logs_by_default" {
  command = plan

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement[*].Sid == ["RequireTls"]
    error_message = "No service may write in the bucket without log_delivery."
  }

  assert {
    condition     = length(data.aws_caller_identity.current) == 0
    error_message = "The account is only read for log_delivery."
  }
}

run "takes_the_logs_of_application_load_balancers" {
  command = plan

  variables {
    log_delivery = { sources = ["application_load_balancer"] }
    require_tls  = false
  }

  assert {
    condition = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement == [{
      Sid       = "ApplicationLoadBalancerLogs"
      Effect    = "Allow"
      Principal = { Service = "logdelivery.elasticloadbalancing.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = ["arn:aws:s3:::logs/*AWSLogs/123456789012/*"]
      Condition = { ArnLike = { "aws:SourceArn" = ["arn:aws:elasticloadbalancing:*:123456789012:loadbalancer/*"] } }
    }]
    error_message = "The load balancers of the account that applies must write under AWSLogs, with any prefix, and nothing else."
  }
}

run "takes_the_logs_that_cloudwatch_delivers" {
  command = plan

  variables {
    log_delivery = { sources = ["network_load_balancer", "cloudfront", "vpc_flow_logs"] }
    require_tls  = false
  }

  assert {
    condition = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement == [
      {
        Sid       = "LogDeliveryAcl"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = "s3:GetBucketAcl"
        Resource  = "arn:aws:s3:::logs"
        Condition = {
          StringEquals = { "aws:SourceAccount" = ["123456789012"] }
          ArnLike      = { "aws:SourceArn" = ["arn:aws:logs:*:123456789012:*"] }
        }
      },
      {
        Sid       = "LogDeliveryWrite"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "arn:aws:s3:::logs/*"
        Condition = {
          StringEquals = { "aws:SourceAccount" = ["123456789012"], "s3:x-amz-acl" = "bucket-owner-full-control" }
          ArnLike      = { "aws:SourceArn" = ["arn:aws:logs:*:123456789012:*"] }
        }
      },
    ]
    error_message = "The three services share the same two statements, for the whole bucket and only from the account."
  }
}

run "takes_the_logs_of_a_single_service_that_cloudwatch_delivers" {
  command = plan

  variables {
    log_delivery = { sources = ["cloudfront"] }
    require_tls  = false
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement[*].Sid == ["LogDeliveryAcl", "LogDeliveryWrite"]
    error_message = "One of the services that CloudWatch delivers for is enough for its statements."
  }
}

run "takes_the_access_logs_of_s3" {
  command = plan

  variables {
    log_delivery = { sources = ["s3_server_access"] }
    require_tls  = false
  }

  assert {
    condition = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement == [{
      Sid       = "S3ServerAccessLogs"
      Effect    = "Allow"
      Principal = { Service = "logging.s3.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = "arn:aws:s3:::logs/*"
      Condition = { StringEquals = { "aws:SourceAccount" = ["123456789012"] } }
    }]
    error_message = "The buckets of the account must write with any prefix, and nothing else."
  }
}

run "takes_the_logs_of_cloudtrail" {
  command = plan

  variables {
    log_delivery = { sources = ["cloudtrail"] }
    require_tls  = false
  }

  assert {
    condition = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement == [
      {
        Sid       = "CloudTrailAcl"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:GetBucketAcl"
        Resource  = "arn:aws:s3:::logs"
        Condition = { ArnLike = { "aws:SourceArn" = ["arn:aws:cloudtrail:*:123456789012:trail/*"] } }
      },
      {
        Sid       = "CloudTrailWrite"
        Effect    = "Allow"
        Principal = { Service = "cloudtrail.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = ["arn:aws:s3:::logs/*AWSLogs/123456789012/*"]
        Condition = {
          StringEquals = { "s3:x-amz-acl" = "bucket-owner-full-control" }
          ArnLike      = { "aws:SourceArn" = ["arn:aws:cloudtrail:*:123456789012:trail/*"] }
        }
      },
    ]
    error_message = "The trails of the account must write under AWSLogs, with any prefix, and nothing else."
  }
}

run "takes_the_logs_of_the_given_accounts" {
  command = plan

  variables {
    log_delivery = { sources = ["application_load_balancer", "s3_server_access"], account_ids = ["210987654321", "111122223333"] }
    require_tls  = false
  }

  assert {
    condition     = length(data.aws_caller_identity.current) == 0
    error_message = "The account that applies is not read when the accounts are given."
  }

  assert {
    condition = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement[0].Resource == [
      "arn:aws:s3:::logs/*AWSLogs/111122223333/*",
      "arn:aws:s3:::logs/*AWSLogs/210987654321/*",
    ]
    error_message = "Each account must write under its own path."
  }

  assert {
    condition = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement[0].Condition.ArnLike["aws:SourceArn"] == [
      "arn:aws:elasticloadbalancing:*:111122223333:loadbalancer/*",
      "arn:aws:elasticloadbalancing:*:210987654321:loadbalancer/*",
    ]
    error_message = "Only the load balancers of the given accounts may write."
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement[1].Condition.StringEquals["aws:SourceAccount"] == ["111122223333", "210987654321"]
    error_message = "Only the buckets of the given accounts may write."
  }
}

run "adds_the_documents_to_the_statements_of_the_logs" {
  command = plan

  variables {
    log_delivery = {
      sources = ["application_load_balancer", "network_load_balancer", "cloudfront", "cloudtrail", "s3_server_access", "vpc_flow_logs"]
    }
    access_policies = {
      partner = { json = "{\"Statement\":{\"Sid\":\"Partner\",\"Effect\":\"Allow\"}}" }
    }
  }

  assert {
    condition = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement[*].Sid == [
      "RequireTls", "ApplicationLoadBalancerLogs", "LogDeliveryAcl", "LogDeliveryWrite",
      "S3ServerAccessLogs", "CloudTrailAcl", "CloudTrailWrite", "Partner",
    ]
    error_message = "The policy must have the statements of the module, of each service and of each document."
  }
}

run "refuses_a_sid_of_the_logs_in_a_document" {
  command = plan

  variables {
    log_delivery    = { sources = ["s3_server_access"] }
    access_policies = { mine = { json = "{\"Statement\":[{\"Sid\":\"S3ServerAccessLogs\"}]}" } }
  }

  expect_failures = [aws_s3_bucket_policy.this]
}

run "refuses_a_service_that_it_does_not_know" {
  command = plan

  variables {
    log_delivery = { sources = ["application_load_balancer", "alb"] }
  }

  expect_failures = [var.log_delivery]
}

run "refuses_a_log_delivery_without_a_service" {
  command = plan

  variables {
    log_delivery = { sources = [] }
  }

  expect_failures = [var.log_delivery]
}

run "refuses_a_log_delivery_without_an_account" {
  command = plan

  variables {
    log_delivery = { sources = ["cloudtrail"], account_ids = [] }
  }

  expect_failures = [var.log_delivery]
}

run "refuses_an_account_that_is_not_an_id" {
  command = plan

  variables {
    log_delivery = { sources = ["cloudtrail"], account_ids = ["123456789012", "production"] }
  }

  expect_failures = [var.log_delivery]
}

run "refuses_logs_that_do_not_go_to_a_bucket_with_a_kms_key" {
  command = plan

  variables {
    encryption   = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" }
    log_delivery = { sources = ["application_load_balancer", "cloudtrail"] }
  }

  expect_failures = [var.log_delivery]
}

run "accepts_the_other_logs_in_a_bucket_with_a_kms_key" {
  command = plan

  variables {
    encryption   = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" }
    log_delivery = { sources = ["network_load_balancer", "cloudfront", "vpc_flow_logs", "cloudtrail"] }
  }

  assert {
    condition     = length(jsondecode(aws_s3_bucket_policy.this[0].policy).Statement) == 5
    error_message = "The services that write with a KMS key must be accepted."
  }
}

run "refuses_the_access_logs_of_s3_in_a_bucket_with_object_lock" {
  command = plan

  variables {
    object_lock  = {}
    log_delivery = { sources = ["s3_server_access", "cloudtrail"] }
  }

  expect_failures = [var.log_delivery]
}
