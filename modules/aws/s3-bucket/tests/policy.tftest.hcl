# The policy names the bucket, and a plan does not know its ARN yet.
mock_provider "aws" {
  mock_resource "aws_s3_bucket" {
    defaults        = { arn = "arn:aws:s3:::photos" }
    override_during = plan
  }
}

variables {
  name = "photos"
}

run "refuses_requests_without_https_by_default" {
  command = plan

  assert {
    condition = jsondecode(aws_s3_bucket_policy.this[0].policy) == {
      Version = "2012-10-17"
      Statement = [{
        Sid       = "RequireTls"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource  = ["arn:aws:s3:::photos", "arn:aws:s3:::photos/*"]
        Condition = { Bool = { "aws:SecureTransport" = "false" } }
      }]
    }
    error_message = "The policy must refuse every request without HTTPS, to the bucket and to its objects, and allow nothing."
  }
}

run "takes_a_null_as_the_default" {
  command = plan

  variables {
    require_tls     = null
    access_policies = null
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement[*].Sid == ["RequireTls"]
    error_message = "A null from who passes variables on must mean the default of the module."
  }
}

run "accepts_requests_without_https_only_on_request" {
  command = plan

  variables {
    require_tls = false
  }

  assert {
    condition     = length(aws_s3_bucket_policy.this) == 0
    error_message = "No policy is expected when there is nothing to write in it."
  }
}

run "adds_the_documents_to_the_policy_of_the_module" {
  command = plan

  variables {
    access_policies = {
      partner = { file = "tests/access-policy.json" }
      reader = {
        json = <<-EOT
          {
            "Version": "2012-10-17",
            "Statement": [
              {"Sid": "List", "Effect": "Allow", "Principal": "*", "Action": "s3:ListBucket", "Resource": "arn:aws:s3:::photos"},
              {"Sid": "Read", "Effect": "Allow", "Principal": "*", "Action": "s3:GetObject", "Resource": "arn:aws:s3:::photos/*"}
            ]
          }
        EOT
      }
    }
  }

  assert {
    condition     = toset(jsondecode(aws_s3_bucket_policy.this[0].policy).Statement[*].Sid) == toset(["RequireTls", "ReportsForPartner", "List", "Read"])
    error_message = "The policy must have the statements of the module and of every document, from a file or from the code."
  }
}

run "writes_the_documents_alone_when_https_is_not_required" {
  command = plan

  variables {
    require_tls     = false
    access_policies = { partner = { file = "tests/access-policy.json" } }
  }

  assert {
    condition     = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement[*].Sid == ["ReportsForPartner"]
    error_message = "The policy must only have what the document says."
  }
}

# aws_iam_policy_document drops a condition whose value is a number, and this one would refuse every read.
run "keeps_a_numeric_condition_and_a_single_statement" {
  command = plan

  variables {
    access_policies = {
      old_links = {
        json = <<-EOT
          {
            "Statement": {
              "Sid": "OldLinks",
              "Effect": "Deny",
              "Principal": "*",
              "Action": "s3:GetObject",
              "Resource": "arn:aws:s3:::photos/*",
              "Condition": {"NumericGreaterThan": {"s3:signatureAge": 600000}}
            }
          }
        EOT
      }
    }
  }

  assert {
    condition = jsondecode(aws_s3_bucket_policy.this[0].policy).Statement[1] == {
      Sid       = "OldLinks"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:GetObject"
      Resource  = "arn:aws:s3:::photos/*"
      Condition = { NumericGreaterThan = { "s3:signatureAge" = 600000 } }
    }
    error_message = "A statement must reach AWS as it was written, whether or not Statement is a list."
  }
}

run "accepts_statements_without_a_sid" {
  command = plan

  variables {
    access_policies = {
      partner = { json = "{\"Statement\":[{\"Effect\":\"Allow\"},{\"Effect\":\"Deny\"}]}" }
    }
  }

  assert {
    condition     = length(jsondecode(aws_s3_bucket_policy.this[0].policy).Statement) == 3
    error_message = "Sid is optional, and statements without one repeat nothing."
  }
}

run "accepts_statements_with_an_empty_sid" {
  command = plan

  variables {
    access_policies = {
      readers = { json = jsonencode({ Statement = [
        { Sid = "", Effect = "Allow", Principal = "*", Action = "s3:GetObject", Resource = "arn:aws:s3:::photos/a/*" },
        { Sid = "", Effect = "Allow", Principal = "*", Action = "s3:GetObject", Resource = "arn:aws:s3:::photos/b/*" },
      ] }) }
    }
  }

  assert {
    condition     = length(jsondecode(aws_s3_bucket_policy.this[0].policy).Statement) == 3
    error_message = "An empty Sid is the same as none, and may come more than once."
  }
}

run "accepts_a_policy_of_20_kb" {
  command = plan

  variables {
    require_tls = false
    # Around the Sid, the policy has 49 characters.
    access_policies = {
      long = { json = jsonencode({ Statement = [{ Sid = format("%020431d", 0) }] }) }
    }
  }

  assert {
    condition     = length(aws_s3_bucket_policy.this[0].policy) == 20480
    error_message = "The limit of AWS must be accepted."
  }
}

run "refuses_a_policy_of_more_than_20_kb" {
  command = plan

  variables {
    require_tls = false
    access_policies = {
      long = { json = jsonencode({ Statement = [{ Sid = format("%020432d", 0) }] }) }
    }
  }

  expect_failures = [aws_s3_bucket_policy.this]
}

run "refuses_a_sid_of_the_module_in_a_document" {
  command = plan

  variables {
    access_policies = {
      https = { json = "{\"Statement\":[{\"Sid\":\"RequireTls\",\"Effect\":\"Allow\"}]}" }
    }
  }

  expect_failures = [aws_s3_bucket_policy.this]
}

run "refuses_a_sid_repeated_in_two_documents" {
  command = plan

  variables {
    access_policies = {
      one = { json = "{\"Statement\":[{\"Sid\":\"Partner\",\"Effect\":\"Allow\"}]}" }
      two = { json = "{\"Statement\":[{\"Sid\":\"Partner\",\"Effect\":\"Deny\"}]}" }
    }
  }

  expect_failures = [aws_s3_bucket_policy.this]
}

run "refuses_a_sid_repeated_in_one_document" {
  command = plan

  variables {
    access_policies = {
      partner = { json = "{\"Statement\":[{\"Sid\":\"Partner\",\"Effect\":\"Allow\"},{\"Sid\":\"Partner\",\"Effect\":\"Deny\"}]}" }
    }
  }

  expect_failures = [aws_s3_bucket_policy.this]
}

run "refuses_a_document_with_both_json_and_file" {
  command = plan

  variables {
    access_policies = {
      partner = { json = "{\"Statement\":[]}", file = "tests/access-policy.json" }
    }
  }

  expect_failures = [var.access_policies]
}

run "refuses_a_document_with_neither_json_nor_file" {
  command = plan

  variables {
    access_policies = {
      partner = {}
    }
  }

  expect_failures = [var.access_policies]
}

run "refuses_a_document_that_is_not_a_policy" {
  command = plan

  variables {
    access_policies = {
      partner = { json = "{\"Statements\":[]}" }
    }
  }

  expect_failures = [var.access_policies]
}
