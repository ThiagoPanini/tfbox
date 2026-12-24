mock_provider "aws" {}

variables {
  name = "orders"
  trust_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "lambda.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

run "creates_only_a_role_without_permissions_by_default" {
  command = plan

  assert {
    condition     = aws_iam_role.this.name == "orders"
    error_message = "The role must have the given name."
  }

  assert {
    condition     = jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Principal.Service == "lambda.amazonaws.com"
    error_message = "The role must have the given trust policy."
  }

  assert {
    condition     = aws_iam_role.this.force_detach_policies
    error_message = "A policy attached outside of the module must not prevent the destruction of the role."
  }

  assert {
    condition = (
      length(aws_iam_policy.this) == 0 &&
      length(aws_iam_role_policy_attachment.this) == 0 &&
      length(aws_iam_role_policy_attachment.existing) == 0 &&
      length(output.policy_arns) == 0
    )
    error_message = "A role must have no permission that was not asked for."
  }
}

run "creates_a_policy_from_each_template" {
  command = plan

  variables {
    policy_templates = {
      directory = "tests/policies"
      variables = {
        table_arn = "arn:aws:dynamodb:ca-central-1:123456789012:table/orders"
        topic_arn = "arn:aws:sns:ca-central-1:123456789012:orders"
      }
    }
  }

  assert {
    condition     = toset(keys(aws_iam_policy.this)) == toset(["read-orders", "publish", "describe.v2"])
    error_message = "Each .json or .tpl file, and no other, must become a policy."
  }

  assert {
    condition     = aws_iam_policy.this["describe.v2"].name == "orders-describe.v2"
    error_message = "A policy must have the name of the role followed by the name of the template."
  }

  assert {
    condition     = alltrue([for policy in aws_iam_policy.this : startswith(policy.name, var.name)])
    error_message = "The name of every policy must start with the name of the role."
  }

  assert {
    condition     = jsondecode(aws_iam_policy.this["publish"].policy).Statement[0].Resource == "arn:aws:sns:ca-central-1:123456789012:orders"
    error_message = "The policy must have the values of the template variables."
  }

  assert {
    condition     = strcontains(aws_iam_policy.this["read-orders"].policy, "$${aws:PrincipalTag/team}")
    error_message = "An escaped IAM policy variable must reach the policy."
  }
}

run "accepts_a_sensitive_template_variable" {
  command = plan

  variables {
    policy_templates = {
      directory = "tests/policies"
      variables = {
        table_arn = sensitive("arn:aws:dynamodb:ca-central-1:123456789012:table/orders")
        topic_arn = "arn:aws:sns:ca-central-1:123456789012:orders"
      }
    }
  }

  assert {
    condition     = length(aws_iam_role_policy_attachment.this) == 3
    error_message = "A sensitive value in a template must not prevent the plan."
  }
}

run "rejects_a_directory_without_templates" {
  command = plan

  variables {
    policy_templates = { directory = "tests/missing" }
  }

  expect_failures = [var.policy_templates]
}

run "attaches_the_rendered_and_the_existing_policies" {
  command = plan

  variables {
    policy_templates = {
      directory = "tests/policies"
      variables = {
        table_arn = "arn:aws:dynamodb:ca-central-1:123456789012:table/orders"
        topic_arn = "arn:aws:sns:ca-central-1:123456789012:orders"
      }
    }
    existing_policy_arns = {
      logs = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
    }
  }

  override_resource {
    target          = aws_iam_policy.this["publish"]
    override_during = plan
    values = {
      arn = "arn:aws:iam::123456789012:policy/orders-publish"
    }
  }

  assert {
    condition = (
      length(aws_iam_role_policy_attachment.this) == 3 &&
      aws_iam_role_policy_attachment.this["publish"].role == "orders" &&
      aws_iam_role_policy_attachment.this["publish"].policy_arn == "arn:aws:iam::123456789012:policy/orders-publish"
    )
    error_message = "Every rendered policy must be attached to the role."
  }

  assert {
    condition = (
      length(aws_iam_role_policy_attachment.existing) == 1 &&
      aws_iam_role_policy_attachment.existing["logs"].role == "orders" &&
      aws_iam_role_policy_attachment.existing["logs"].policy_arn == "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
    )
    error_message = "Every existing policy must be attached to the role."
  }

  assert {
    condition = (
      toset(keys(output.policy_arns)) == toset(["read-orders", "publish", "describe.v2"]) &&
      output.policy_arns["publish"] == "arn:aws:iam::123456789012:policy/orders-publish"
    )
    error_message = "The output must have the ARN of each rendered policy, by template name."
  }
}

run "sets_the_permissions_boundary" {
  command = plan

  variables {
    permissions_boundary_arn = "arn:aws:iam::123456789012:policy/boundary"
  }

  assert {
    condition     = aws_iam_role.this.permissions_boundary == "arn:aws:iam::123456789012:policy/boundary"
    error_message = "The role must have the given permissions boundary."
  }
}

run "tags_the_role_and_the_policies" {
  command = plan

  variables {
    policy_templates = {
      directory = "tests/policies"
      variables = {
        table_arn = "arn:aws:dynamodb:ca-central-1:123456789012:table/orders"
        topic_arn = "arn:aws:sns:ca-central-1:123456789012:orders"
      }
    }
    tags = { team = "orders" }
  }

  assert {
    condition     = aws_iam_role.this.tags == tomap({ team = "orders" })
    error_message = "The role must have the given tags."
  }

  assert {
    condition     = alltrue([for policy in aws_iam_policy.this : policy.tags == tomap({ team = "orders" })])
    error_message = "Every rendered policy must have the given tags."
  }
}

run "rejects_a_name_with_a_path" {
  command = plan

  variables {
    name = "team/orders"
  }

  expect_failures = [var.name]
}

run "rejects_a_name_of_65_characters" {
  command = plan

  variables {
    name = join("", [for _ in range(65) : "x"])
  }

  expect_failures = [var.name]
}

run "rejects_the_path_of_a_trust_policy" {
  command = plan

  variables {
    trust_policy = "trust-policy.json"
  }

  expect_failures = [var.trust_policy]
}

run "rejects_an_existing_policy_given_by_name" {
  command = plan

  variables {
    existing_policy_arns = { logs = "AWSLambdaBasicExecutionRole" }
  }

  expect_failures = [var.existing_policy_arns]
}

run "rejects_an_empty_permissions_boundary" {
  command = plan

  variables {
    permissions_boundary_arn = ""
  }

  expect_failures = [var.permissions_boundary_arn]
}

run "accepts_policies_that_depend_on_what_is_created_with_the_role" {
  command = plan

  module {
    source = "./examples/complete"
  }

  variables {
    name_prefix              = "test-"
    permissions_boundary_arn = "arn:aws:iam::123456789012:policy/boundary"
  }

  assert {
    condition     = output.name == "test-complete" && toset(keys(output.policy_arns)) == toset(["publish-orders", "read-itself"])
    error_message = "Neither a template with the ARN of the role nor an existing policy that is still to be created may prevent the plan."
  }
}

run "rejects_a_template_that_allows_everything" {
  command = plan

  variables {
    policy_templates = {
      directory = "tests/statement"
      variables = {
        statement = jsonencode({ Effect = "Allow", Action = "*", Resource = "*" })
      }
    }
  }

  expect_failures = [aws_iam_policy.this]
}

run "rejects_a_template_that_allows_a_whole_service_on_every_resource" {
  command = plan

  variables {
    policy_templates = {
      directory = "tests/statement"
      variables = {
        statement = jsonencode([{ Effect = "Allow", Action = ["sqs:SendMessage", "s3:*"], Resource = ["*"] }])
      }
    }
  }

  expect_failures = [aws_iam_policy.this]
}

run "rejects_a_template_that_allows_everything_but_some_actions" {
  command = plan

  variables {
    policy_templates = {
      directory = "tests/statement"
      variables = {
        statement = jsonencode([{ Effect = "Allow", NotAction = "iam:*", Resource = "*" }])
      }
    }
  }

  expect_failures = [aws_iam_policy.this]
}

run "rejects_a_template_that_allows_a_whole_service_on_everything_but_some_resources" {
  command = plan

  variables {
    policy_templates = {
      directory = "tests/statement"
      variables = {
        statement = jsonencode([{ Effect = "Allow", Action = "s3:*", NotResource = "arn:aws:s3:::orders" }])
      }
    }
  }

  expect_failures = [aws_iam_policy.this]
}

run "accepts_a_template_with_wildcards_in_a_narrow_statement" {
  command = plan

  variables {
    policy_templates = {
      directory = "tests/statement"
      variables = {
        statement = jsonencode([
          { Effect = "Allow", Action = "sqs:*", Resource = "arn:aws:sqs:ca-central-1:123456789012:orders" },
          { Effect = "Allow", Action = "sqs:ListQueues", Resource = "*" },
          { Effect = "Deny", Action = "*", Resource = "*" },
        ])
      }
    }
  }

  assert {
    condition     = aws_iam_policy.this["policy"].name == "orders-policy"
    error_message = "A whole service on one resource, one action on every resource and a denial must be accepted."
  }
}

run "accepts_any_principal_under_a_condition" {
  command = plan

  variables {
    trust_policy = jsonencode({
      Version = "2012-10-17"
      Statement = [{
        Effect    = "Allow"
        Principal = { AWS = "*" }
        Action    = "sts:AssumeRole"
        Condition = { StringEquals = { "aws:PrincipalOrgID" = "o-abcdefghij" } }
      }]
    })
  }

  assert {
    condition     = strcontains(aws_iam_role.this.assume_role_policy, "o-abcdefghij")
    error_message = "A trust policy open to any principal that meets a condition must be accepted."
  }
}

run "rejects_a_trust_policy_open_to_anyone" {
  command = plan

  variables {
    trust_policy = jsonencode({
      Version   = "2012-10-17"
      Statement = { Effect = "Allow", Principal = "*", Action = "sts:AssumeRole" }
    })
  }

  expect_failures = [var.trust_policy]
}

run "rejects_a_trust_policy_open_to_any_aws_principal" {
  command = plan

  variables {
    trust_policy = jsonencode({
      Version   = "2012-10-17"
      Statement = [{ Effect = "Allow", Principal = { AWS = ["*"] }, Action = "sts:AssumeRole" }]
    })
  }

  expect_failures = [var.trust_policy]
}
