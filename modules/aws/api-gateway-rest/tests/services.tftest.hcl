mock_provider "aws" {
  override_during = plan

  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      id            = "a1b2c3d4e5"
      region        = "ca-central-1"
      execution_arn = "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5"
    }
  }

  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:ca-central-1:123456789012:log-group:/aws/apigateway/shop"
    }
  }
}

variables {
  name = "shop"
  integrations = {
    queue = {
      service = {
        subtype  = "SQS-SendMessage"
        role_arn = "arn:aws:iam::123456789012:role/shop"
        parameters = {
          QueueUrl       = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders"
          MessageBody    = "$request.body"
          MessageGroupId = "$request.header.x-group"
        }
      }
    }
  }
  routes = {
    "POST /orders" = { integration = "queue", authorization = "iam" }
  }
}

run "sends_a_message_to_a_queue" {
  command = plan

  assert {
    condition = { for field, value in jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post["x-amazon-apigateway-integration"] : field => value if !contains(["requestTemplates", "responses"], field) } == {
      type                = "aws"
      httpMethod          = "POST"
      uri                 = "arn:aws:apigateway:ca-central-1:sqs:path/123456789012/orders"
      credentials         = "arn:aws:iam::123456789012:role/shop"
      passthroughBehavior = "never"
      timeoutInMillis     = 29000
      requestParameters = {
        "integration.request.header.Content-Type" = "'application/x-amz-json-1.0'"
        "integration.request.header.X-Amz-Target" = "'AmazonSQS.SendMessage'"
      }
    }
    error_message = "The API must run the action with the role, in the protocol of the service."
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post["x-amazon-apigateway-integration"].responses == {
      default = { statusCode = "200", contentHandling = "CONVERT_TO_TEXT" }
      "4\\d{2}" = {
        statusCode        = "400"
        contentHandling   = "CONVERT_TO_TEXT"
        responseTemplates = { "application/json" = "{\"message\":\"Bad Request\"}" }
      }
      "5\\d{2}" = {
        statusCode        = "502"
        contentHandling   = "CONVERT_TO_TEXT"
        responseTemplates = { "application/json" = "{\"message\":\"Bad Gateway\"}" }
      }
    }
    error_message = "The error of a service must not reach the caller, and the answer is text."
  }

  assert {
    condition = (
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post["x-amazon-apigateway-integration"].requestTemplates) == ["application/json"] &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "\"QueueUrl\":\"https://sqs.ca-central-1.amazonaws.com/123456789012/orders\"") &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "\"MessageBody\":\"") &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "$input.body") &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "equalsIgnoreCase('x-group')") &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], ",\"MessageGroupId\":")
    )
    error_message = "The template must write each parameter from where it says."
  }

  assert {
    condition = (
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post.responses) == ["200", "400", "502"] &&
      !can(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post.requestBody)
    )
    error_message = "The method must declare the statuses it answers with."
  }
}

run "writes_a_constant_by_its_codes" {
  command = plan

  variables {
    integrations = {
      queue = {
        service = {
          subtype    = "SQS-SendMessage"
          role_arn   = "arn:aws:iam::123456789012:role/shop"
          parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "cost $5 #tag \\ \"x\"" }
        }
      }
    }
  }

  assert {
    condition     = strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "\"MessageBody\":\"cost \\u00245 \\u0023tag \\u005c \\\"x\\\"\"")
    error_message = "A constant must never be read as a variable, a directive or an escape of the template."
  }
}

run "runs_each_of_the_ten_actions" {
  command = plan

  variables {
    integrations = {
      appconfig = { service = { subtype = "AppConfig-GetConfiguration", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { Application = "shop", Environment = "live", Configuration = "flags", ClientId = "$context.requestId" } } }
      events    = { service = { subtype = "EventBridge-PutEvents", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { Source = "shop", DetailType = "order", Detail = "$request.body" } } }
      kinesis   = { service = { subtype = "Kinesis-PutRecord", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { StreamName = "orders", PartitionKey = "$request.path.id", Data = "$request.body" } } }
      delete    = { service = { subtype = "SQS-DeleteMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", ReceiptHandle = "$request.querystring.handle" } } }
      purge     = { service = { subtype = "SQS-PurgeQueue", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", Region = "us-east-1" } } }
      receive   = { service = { subtype = "SQS-ReceiveMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MaxNumberOfMessages = "10" } } }
      send      = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping" } } }
      start     = { service = { subtype = "StepFunctions-StartExecution", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { StateMachineArn = "arn:aws:states:ca-central-1:123456789012:stateMachine:orders", Input = "$request.body" } } }
      sync      = { service = { subtype = "StepFunctions-StartSyncExecution", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { StateMachineArn = "arn:aws:states:ca-central-1:123456789012:stateMachine:orders" } } }
      stop      = { service = { subtype = "StepFunctions-StopExecution", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { ExecutionArn = "$request.body.execution" } } }
    }
    routes = {
      "GET /appconfig"       = { integration = "appconfig", authorization = "iam" }
      "POST /events"         = { integration = "events", authorization = "iam" }
      "POST /kinesis/{id}"   = { integration = "kinesis", authorization = "iam" }
      "DELETE /messages"     = { integration = "delete", authorization = "iam" }
      "POST /purge"          = { integration = "purge", authorization = "iam" }
      "GET /messages"        = { integration = "receive", authorization = "iam" }
      "POST /messages"       = { integration = "send", authorization = "iam" }
      "POST /executions"     = { integration = "start", authorization = "iam" }
      "POST /executions/now" = { integration = "sync", authorization = "iam" }
      "DELETE /executions"   = { integration = "stop", authorization = "iam" }
    }
  }

  assert {
    condition = [for key in ["GET /appconfig", "POST /events", "POST /kinesis/{id}", "DELETE /messages", "POST /purge", "GET /messages", "POST /messages", "POST /executions", "POST /executions/now", "DELETE /executions"] :
      try(jsondecode(aws_api_gateway_rest_api_put.this.body).paths[split(" ", key)[1]][lower(split(" ", key)[0])]["x-amazon-apigateway-integration"].requestParameters["integration.request.header.X-Amz-Target"], "")
      ] == [
      "",
      "'AWSEvents.PutEvents'",
      "'Kinesis_20131202.PutRecord'",
      "'AmazonSQS.DeleteMessage'",
      "'AmazonSQS.PurgeQueue'",
      "'AmazonSQS.ReceiveMessage'",
      "'AmazonSQS.SendMessage'",
      "'AWSStepFunctions.StartExecution'",
      "'AWSStepFunctions.StartSyncExecution'",
      "'AWSStepFunctions.StopExecution'",
    ]
    error_message = "Each action must be named as its service takes it."
  }

  assert {
    condition = [for key in ["POST /events", "POST /kinesis/{id}", "POST /purge", "POST /executions/now"] :
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths[split(" ", key)[1]][lower(split(" ", key)[0])]["x-amazon-apigateway-integration"].uri
      ] == [
      "arn:aws:apigateway:ca-central-1:events:action/PutEvents",
      "arn:aws:apigateway:ca-central-1:kinesis:action/PutRecord",
      "arn:aws:apigateway:us-east-1:sqs:path/123456789012/orders",
      "arn:aws:apigateway:ca-central-1:states:action/StartSyncExecution",
    ]
    error_message = "Each action must go to its service, in the region of the API or in the one given."
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/appconfig"].get["x-amazon-apigateway-integration"].httpMethod == "GET" && jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/appconfig"].get["x-amazon-apigateway-integration"].requestParameters == {
      "integration.request.path.Application"      = "'shop'"
      "integration.request.path.Environment"      = "'live'"
      "integration.request.path.Configuration"    = "'flags'"
      "integration.request.querystring.client_id" = "context.requestId"
    }
    error_message = "AppConfig takes its parameters in the address, and no body."
  }

  assert {
    condition = (
      startswith(trimspace(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/events"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"]), "#set") &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/events"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "{\"Entries\":[{") &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/executions"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "\"stateMachineArn\":") &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/kinesis/{id}"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "$util.base64Encode($raw0_0)") &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/messages"].get["x-amazon-apigateway-integration"].requestTemplates["application/json"], "\"MaxNumberOfMessages\":10")
    )
    error_message = "Each template must write the fields as its action takes them."
  }
}

run "runs_an_action_of_any_service_with_a_template" {
  command = plan

  variables {
    integrations = {
      table = {
        service = {
          action        = "dynamodb:action/PutItem"
          role_arn      = "arn:aws:iam::123456789012:role/shop"
          template      = "{\"TableName\":\"orders\",\"Item\":$input.json('$')}"
          content_types = ["application/json", "text/plain"]
        }
        request_parameters = { "overwrite:header.x-source" = "api" }
      }
      list = { service = { action = "s3:path/shop-files", method = "GET", role_arn = "arn:aws:iam::123456789012:role/shop" } }
    }
    routes = {
      "POST /orders" = { integration = "table", authorization = "iam" }
      "GET /files"   = { integration = "list", authorization = "iam" }
    }
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post["x-amazon-apigateway-integration"] == {
      type                = "aws"
      httpMethod          = "POST"
      uri                 = "arn:aws:apigateway:ca-central-1:dynamodb:action/PutItem"
      credentials         = "arn:aws:iam::123456789012:role/shop"
      passthroughBehavior = "never"
      timeoutInMillis     = 29000
      requestParameters   = { "integration.request.header.x-source" = "'api'" }
      requestTemplates = {
        "application/json" = "{\"TableName\":\"orders\",\"Item\":$input.json('$')}"
        "text/plain"       = "{\"TableName\":\"orders\",\"Item\":$input.json('$')}"
      }
      responses = {
        default = { statusCode = "200", contentHandling = "CONVERT_TO_TEXT" }
        "4\\d{2}" = {
          statusCode        = "400"
          contentHandling   = "CONVERT_TO_TEXT"
          responseTemplates = { "application/json" = "{\"message\":\"Bad Request\"}" }
        }
        "5\\d{2}" = {
          statusCode        = "502"
          contentHandling   = "CONVERT_TO_TEXT"
          responseTemplates = { "application/json" = "{\"message\":\"Bad Gateway\"}" }
        }
      }
    }
    error_message = "An action of the caller must take its template, for each content type."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/files"].get["x-amazon-apigateway-integration"].httpMethod == "GET" &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/files"].get["x-amazon-apigateway-integration"].passthroughBehavior == "when_no_match" &&
      !can(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/files"].get["x-amazon-apigateway-integration"].requestTemplates)
    )
    error_message = "Without a template, the request must go as it came."
  }
}

run "gives_the_answer_of_a_service_to_a_page_of_another_origin" {
  command = plan

  variables {
    cors = { allow_origins = ["https://shop.example.com"], expose_headers = ["x-id"] }
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post["x-amazon-apigateway-integration"].responses.default.responseParameters == {
      "method.response.header.Access-Control-Allow-Origin"   = "'https://shop.example.com'"
      "method.response.header.Access-Control-Expose-Headers" = "'x-id'"
    }
    error_message = "The answer of a service must carry the headers of CORS."
  }

  assert {
    condition     = keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post.responses["502"].headers) == ["Access-Control-Allow-Origin", "Access-Control-Expose-Headers"]
    error_message = "The method must declare the headers that it answers with."
  }
}

run "rejects_a_subtype_along_with_an_action" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-PurgeQueue", action = "sqs:path/", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_service_without_a_subtype_nor_an_action" {
  command = plan

  variables {
    integrations = { queue = { service = { role_arn = "arn:aws:iam::123456789012:role/shop" } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_template_of_a_subtype" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping" }, template = "{}" } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_method_of_a_subtype" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping" }, method = "PUT" } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_subtype_that_apis_do_not_have" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessages", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = {} } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_parameter_that_the_subtype_does_not_take" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", MessageGroup = "a" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_parameter_along_with_an_action" {
  command = plan

  variables {
    integrations = { queue = { service = { action = "dynamodb:action/PutItem", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { TableName = "orders" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_message_without_its_body" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_required_parameter_without_a_value" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = null } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_value_of_the_request_written_wrong" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", MessageGroupId = "$request.headers.x-group" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_value_of_a_template_in_place_of_one_of_the_request" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", MessageGroupId = "$input.body" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_value_of_the_request_in_a_text_without_braces" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", MessageGroupId = "group-$request.path.id" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_braces_that_read_nothing_of_the_request" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", MessageGroupId = "group-$${request.header}" } } } }
  }

  expect_failures = [var.integrations]
}

# A template would read context.identity.user, followed by the text :name.
run "rejects_a_name_of_context_that_a_template_cuts" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", MessageGroupId = "$context.identity.user:name" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_queue_url_from_the_request" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-PurgeQueue", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "$request.header.x-queue" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_the_name_of_a_queue_in_place_of_its_url" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-PurgeQueue", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "orders" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_region_from_the_request" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", Region = "$request.header.x-region" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_constant_that_is_not_a_number" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", DelaySeconds = "soon" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_number_made_of_two_values" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", DelaySeconds = "1$${request.header.x-delay}" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_constant_that_is_not_json" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", MessageAttributes = "caller=me" } } } }
  }

  expect_failures = [var.integrations]
}

# Only the body and a claim of jwt go into the request as JSON: the rest goes as text, which the service refuses.
run "rejects_json_from_a_header" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", MessageAttributes = "$request.header.x-attributes" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_value_of_the_request_outside_of_a_text_of_json" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", MessageAttributes = "{\"a\":$${request.header.x-a}}" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_data_made_of_two_values" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "Kinesis-PutRecord", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { StreamName = "orders", PartitionKey = "a", Data = "id:$${request.path.id}" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_claim_as_data" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "Kinesis-PutRecord", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { StreamName = "orders", PartitionKey = "a", Data = "$context.authorizer.claims.sub" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_configuration_parameter_made_of_two_values" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "AppConfig-GetConfiguration", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { Application = "shop", Environment = "live", Configuration = "flags", ClientId = "id-$${context.requestId}" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_configuration_parameter_with_a_single_quote" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "AppConfig-GetConfiguration", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { Application = "shop", Environment = "live", Configuration = "flags", ClientId = "shop's" } } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_role_that_is_not_one" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "SQS-PurgeQueue", role_arn = "arn:aws:iam::123456789012:user/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders" } } } }
  }

  expect_failures = [var.integrations]
}

# A binary body would reach the template in base64.
run "rejects_a_template_for_a_binary_type" {
  command = plan

  variables {
    integrations       = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping" } } } }
    binary_media_types = ["application/json"]
  }

  expect_failures = [var.integrations]
}

run "rejects_a_template_of_the_caller_when_every_type_is_binary" {
  command = plan

  variables {
    integrations       = { queue = { service = { action = "dynamodb:action/PutItem", role_arn = "arn:aws:iam::123456789012:role/shop", template = "{}" } } }
    binary_media_types = ["*/*"]
  }

  expect_failures = [var.integrations]
}

run "rejects_a_template_for_a_family_of_binary_types" {
  command = plan

  variables {
    integrations       = { queue = { service = { action = "dynamodb:action/PutItem", role_arn = "arn:aws:iam::123456789012:role/shop", template = "{}", content_types = ["text/plain"] } } }
    binary_media_types = ["text/*"]
  }

  expect_failures = [var.integrations]
}

run "rejects_data_that_is_empty" {
  command = plan

  variables {
    integrations = { queue = { service = { subtype = "Kinesis-PutRecord", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { StreamName = "orders", PartitionKey = "a", Data = "" } } } }
  }

  expect_failures = [var.integrations]
}

# A cognito authorizer gives a claim as text, which would write the request as it came.
run "rejects_json_from_a_claim_of_cognito" {
  command = plan

  variables {
    authorizers  = { members = { cognito = { user_pool_arns = ["arn:aws:cognito-idp:ca-central-1:123456789012:userpool/ca-central-1_abc"] } } }
    integrations = { queue = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", MessageAttributes = "$context.authorizer.claims.attributes" } } } }
    routes       = { "POST /orders" = { integration = "queue", authorization = "members" } }
  }

  expect_failures = [var.routes]
}

run "takes_the_body_and_a_claim_of_jwt_as_json" {
  command = plan

  variables {
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      members = { cognito = { user_pool_arns = ["arn:aws:cognito-idp:ca-central-1:123456789012:userpool/ca-central-1_abc"] } }
    }
    integrations = {
      queue  = { service = { subtype = "SQS-SendMessage", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", MessageBody = "ping", MessageAttributes = "$request.body", MessageGroupId = "$context.authorizer.claims.cognito:username" } } }
      events = { service = { subtype = "EventBridge-PutEvents", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { Source = "shop", DetailType = "order", Detail = "$request.body", Resources = "$${context.authorizer.claims.cognito:groups}" } } }
    }
    routes = {
      "POST /orders" = { integration = "queue", authorization = "members" }
      "POST /events" = { integration = "events", authorization = "login" }
    }
  }
}

run "keeps_the_tables_of_the_validations_equal_to_the_ones_of_the_templates" {
  command = plan

  assert {
    condition = jsonencode({ for name, action in local.service_actions : name => [action.required, action.optional] }) == jsonencode({
      for name, required in local.service_parameters : name => [required, lookup(local.optional_parameters, name, [])]
    })
    error_message = "service_parameters and optional_parameters must have what service_actions has."
  }

  assert {
    condition = (
      jsonencode([for name, kind in local.parameter_kinds : name if kind == "number"]) == jsonencode(local.number_parameters) &&
      jsonencode([for name, kind in local.parameter_kinds : name if kind == "json"]) == jsonencode(local.json_parameters)
    )
    error_message = "number_parameters and json_parameters must have what parameter_kinds has."
  }
}

run "passes_on_a_request_without_a_template_when_every_type_is_binary" {
  command = plan

  variables {
    binary_media_types = ["*/*"]
    integrations = {
      upload = { service = { action = "s3:path/shop-files", role_arn = "arn:aws:iam::123456789012:role/shop" } }
      flags  = { service = { subtype = "AppConfig-GetConfiguration", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { Application = "shop", Environment = "live", Configuration = "flags", ClientId = "a" } } }
    }
    routes = {
      "PUT /files" = { integration = "upload", authorization = "iam" }
      "GET /flags" = { integration = "flags", authorization = "iam" }
    }
  }

  assert {
    condition     = !can(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/files"].put["x-amazon-apigateway-integration"].requestTemplates)
    error_message = "A request without a template must go as it came."
  }
}

run "takes_each_value_where_it_fits" {
  command = plan

  variables {
    integrations = {
      queue = {
        service = {
          subtype  = "SQS-SendMessage"
          role_arn = "arn:aws:iam::123456789012:role/shop"
          parameters = {
            QueueUrl          = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders"
            MessageBody       = "order $${request.path.id} of $${context.authorizer.claims.sub} costs $5"
            MessageAttributes = jsonencode({ caller = { DataType = "String", StringValue = "$${request.header.x-caller}" } })
            DelaySeconds      = "$request.querystring.$delay"
            MessageGroupId    = null
          }
        }
      }
      attributes = {
        service = {
          subtype    = "SQS-ReceiveMessage"
          role_arn   = "arn:aws:iam::123456789012:role/shop"
          parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders", AttributeNames = "$${request.body.names}", Region = null }
        }
      }
      stream = {
        service = {
          subtype    = "Kinesis-PutRecord"
          role_arn   = "arn:aws:iam::123456789012:role/shop"
          parameters = { StreamName = "orders", PartitionKey = "a", Data = "$${request.body.data}", ExplicitHashKey = null }
        }
      }
      price = {
        service = {
          subtype    = "Kinesis-PutRecord"
          role_arn   = "arn:aws:iam::123456789012:role/shop"
          parameters = { StreamName = "orders", PartitionKey = "a", Data = "one record" }
        }
      }
      flags = {
        service = {
          subtype    = "AppConfig-GetConfiguration"
          role_arn   = "arn:aws:iam::123456789012:role/shop"
          parameters = { Application = "shop", Environment = "live", Configuration = "flags", ClientId = "a", ClientConfigurationVersion = null }
        }
      }
    }
    routes = {
      "POST /orders/{id}" = { integration = "queue", authorization = "iam" }
      "GET /messages"     = { integration = "attributes", authorization = "iam" }
      "POST /stream"      = { integration = "stream", authorization = "iam" }
      "POST /price"       = { integration = "price", authorization = "iam" }
      "GET /flags"        = { integration = "flags", authorization = "iam" }
    }
  }

  assert {
    condition     = !strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "MessageGroupId")
    error_message = "A parameter with no value must be left out."
  }

  assert {
    condition     = strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/messages"].get["x-amazon-apigateway-integration"].uri, "arn:aws:apigateway:ca-central-1:sqs:path/")
    error_message = "A Region with no value is the one of the API."
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/flags"].get["x-amazon-apigateway-integration"].requestParameters == {
      "integration.request.path.Application"      = "'shop'"
      "integration.request.path.Environment"      = "'live'"
      "integration.request.path.Configuration"    = "'flags'"
      "integration.request.querystring.client_id" = "'a'"
    }
    error_message = "A parameter of AppConfig with no value must be left out."
  }
}

# The two examples of the description of service.template, each value escaped.
run "takes_the_examples_of_the_description" {
  command = plan

  variables {
    integrations = {
      topic = {
        service = {
          action   = "sns:path//"
          role_arn = "arn:aws:iam::123456789012:role/shop"
          template = "Action=Publish&TopicArn=$util.urlEncode('arn:aws:sns:ca-central-1:123456789012:orders')&Message=$util.urlEncode($input.body)"
        }
        request_parameters = { "overwrite:header.Content-Type" = "application/x-www-form-urlencoded" }
      }
      table = {
        service = {
          action   = "dynamodb:action/PutItem"
          role_arn = "arn:aws:iam::123456789012:role/shop"
          template = <<-VTL
            {
              "TableName": "orders",
              "Item": {
                "id": { "S": "$context.requestId" },
                "payload": { "S": "$util.escapeJavaScript($input.body).replaceAll("\\'", "'")" }
              }
            }
          VTL
        }
      }
    }
    routes = {
      "POST /messages" = { integration = "topic", authorization = "iam" }
      "POST /items"    = { integration = "table", authorization = "iam" }
    }
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/messages"].post["x-amazon-apigateway-integration"].requestParameters["integration.request.header.Content-Type"] == "'application/x-www-form-urlencoded'" &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/items"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "replaceAll(\"\\\\'\", \"'\")")
    )
    error_message = "The templates of the examples must reach the document as they are written."
  }
}
