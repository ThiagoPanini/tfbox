mock_provider "aws" {}

variables {
  name = "shop"
  integrations = {
    jobs = {
      service = {
        subtype  = "SQS-SendMessage"
        role_arn = "arn:aws:iam::123456789012:role/shop-jobs"
        parameters = {
          QueueUrl    = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs"
          MessageBody = "$request.body"
        }
      }
    }
  }
  routes = {
    "POST /jobs" = { integration = "jobs", authorization = "iam" }
  }
}

run "runs_the_action_of_a_service_as_a_role" {
  command = plan

  assert {
    condition = (
      aws_apigatewayv2_integration.this["POST /jobs"].integration_type == "AWS_PROXY" &&
      aws_apigatewayv2_integration.this["POST /jobs"].integration_subtype == "SQS-SendMessage" &&
      aws_apigatewayv2_integration.this["POST /jobs"].credentials_arn == "arn:aws:iam::123456789012:role/shop-jobs" &&
      aws_apigatewayv2_integration.this["POST /jobs"].request_parameters == tomap({
        QueueUrl    = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs"
        MessageBody = "$request.body"
      })
    )
    error_message = "The integration must run the action as the role, with its parameters."
  }

  assert {
    condition = (
      aws_apigatewayv2_integration.this["POST /jobs"].integration_method == null &&
      aws_apigatewayv2_integration.this["POST /jobs"].integration_uri == null &&
      aws_apigatewayv2_integration.this["POST /jobs"].connection_type == "INTERNET" &&
      aws_apigatewayv2_integration.this["POST /jobs"].payload_format_version == "1.0" &&
      aws_apigatewayv2_integration.this["POST /jobs"].timeout_milliseconds == 30000
    )
    error_message = "An action has no method and no address, and only the format 1.0."
  }

  assert {
    condition     = length(aws_lambda_permission.integration) == 0
    error_message = "Only a function takes a permission."
  }
}

# The ten subtypes of HTTP APIs, each one with only what it requires.
run "knows_every_subtype_and_what_it_requires" {
  command = plan

  variables {
    integrations = {
      "AppConfig-GetConfiguration" = { service = { subtype = "AppConfig-GetConfiguration", role_arn = "arn:aws:iam::123456789012:role/api", parameters = {
        Application = "shop", Environment = "prod", Configuration = "flags", ClientId = "api"
      } } }
      "EventBridge-PutEvents" = { service = { subtype = "EventBridge-PutEvents", role_arn = "arn:aws:iam::123456789012:role/api", parameters = {
        Detail = "$request.body", DetailType = "order", Source = "shop"
      } } }
      "Kinesis-PutRecord" = { service = { subtype = "Kinesis-PutRecord", role_arn = "arn:aws:iam::123456789012:role/api", parameters = {
        StreamName = "orders", Data = "$request.body", PartitionKey = "$request.header.x-order"
      } } }
      "SQS-DeleteMessage" = { service = { subtype = "SQS-DeleteMessage", role_arn = "arn:aws:iam::123456789012:role/api", parameters = {
        QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs", ReceiptHandle = "$request.body.receipt"
      } } }
      "SQS-PurgeQueue"     = { service = { subtype = "SQS-PurgeQueue", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs" } } }
      "SQS-ReceiveMessage" = { service = { subtype = "SQS-ReceiveMessage", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs" } } }
      "SQS-SendMessage" = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/api", parameters = {
        QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs", MessageBody = "$request.body"
      } } }
      "StepFunctions-StartExecution"     = { service = { subtype = "StepFunctions-StartExecution", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { StateMachineArn = "arn:aws:states:ca-central-1:123456789012:stateMachine:orders" } } }
      "StepFunctions-StartSyncExecution" = { service = { subtype = "StepFunctions-StartSyncExecution", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { StateMachineArn = "arn:aws:states:ca-central-1:123456789012:stateMachine:orders" } } }
      "StepFunctions-StopExecution"      = { service = { subtype = "StepFunctions-StopExecution", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { ExecutionArn = "$request.body.execution" } } }
    }
    routes = {
      "POST /app-config"   = { integration = "AppConfig-GetConfiguration", authorization = "iam" }
      "POST /events"       = { integration = "EventBridge-PutEvents", authorization = "iam" }
      "POST /records"      = { integration = "Kinesis-PutRecord", authorization = "iam" }
      "DELETE /messages"   = { integration = "SQS-DeleteMessage", authorization = "iam" }
      "DELETE /queue"      = { integration = "SQS-PurgeQueue", authorization = "iam" }
      "GET /messages"      = { integration = "SQS-ReceiveMessage", authorization = "iam" }
      "POST /messages"     = { integration = "SQS-SendMessage", authorization = "iam" }
      "POST /executions"   = { integration = "StepFunctions-StartExecution", authorization = "iam" }
      "POST /quotes"       = { integration = "StepFunctions-StartSyncExecution", authorization = "iam" }
      "DELETE /executions" = { integration = "StepFunctions-StopExecution", authorization = "iam" }
    }
  }

  assert {
    condition     = length(aws_apigatewayv2_integration.this) == 10 && alltrue([for integration in aws_apigatewayv2_integration.this : integration.integration_type == "AWS_PROXY"])
    error_message = "Each of the ten subtypes must be an integration of its own action."
  }
}

run "refuses_a_subtype_that_apis_do_not_have" {
  command = plan

  variables {
    integrations = {
      jobs = { service = { subtype = "SNS-Publish", role_arn = "arn:aws:iam::123456789012:role/api", parameters = {} } }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_a_message_without_its_body" {
  command = plan

  variables {
    integrations = {
      jobs = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs" } } }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_a_deletion_without_the_receipt" {
  command = plan

  variables {
    integrations = {
      jobs = { service = { subtype = "SQS-DeleteMessage", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs" } } }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_an_event_without_its_source" {
  command = plan

  variables {
    integrations = {
      jobs = { service = { subtype = "EventBridge-PutEvents", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { Detail = "$request.body", DetailType = "order" } } }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_a_record_without_its_partition_key" {
  command = plan

  variables {
    integrations = {
      jobs = { service = { subtype = "Kinesis-PutRecord", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { StreamName = "orders", Data = "$request.body" } } }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_a_configuration_without_its_client" {
  command = plan

  variables {
    integrations = {
      jobs = { service = { subtype = "AppConfig-GetConfiguration", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { Application = "shop", Environment = "prod", Configuration = "flags" } } }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_an_execution_without_its_state_machine" {
  command = plan

  variables {
    integrations = {
      jobs = { service = { subtype = "StepFunctions-StartExecution", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { Input = "$request.body" } } }
    }
  }

  expect_failures = [var.integrations]
}

# A null comes from an output with no value, such as the URL of a queue that was not created.
run "refuses_a_required_parameter_without_a_value" {
  command = plan

  variables {
    integrations = {
      jobs = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { QueueUrl = null, MessageBody = "$request.body" } } }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_a_role_that_is_not_one" {
  command = plan

  variables {
    integrations = {
      jobs = { service = { subtype = "SQS-PurgeQueue", role_arn = "arn:aws:iam::123456789012:policy/api", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs" } } }
    }
  }

  expect_failures = [var.integrations]
}

# What the service receives goes in parameters.
run "refuses_changes_to_the_request_of_a_service" {
  command = plan

  variables {
    integrations = {
      jobs = {
        service            = { subtype = "SQS-PurgeQueue", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs" } }
        request_parameters = { "append:header.x-shop" = "orders" }
      }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_changes_to_the_answer_of_a_service" {
  command = plan

  variables {
    integrations = {
      jobs = {
        service             = { subtype = "SQS-PurgeQueue", role_arn = "arn:aws:iam::123456789012:role/api", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs" } }
        response_parameters = { "200" = { "append:header.x-shop" = "orders" } }
      }
    }
  }

  expect_failures = [var.integrations]
}
