mock_provider "aws" {}

variables {
  name = "shop"
  integrations = {
    orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
  }
  routes = {
    "GET /orders"  = { integration = "orders", authorization = "iam" }
    "POST /orders" = { integration = "orders", authorization = "iam" }
  }
}

run "publishes_every_change_in_a_single_stage" {
  command = plan

  assert {
    condition     = aws_apigatewayv2_stage.this.name == "$default" && aws_apigatewayv2_stage.this.auto_deploy
    error_message = "The API must have only the $default stage, published on every change."
  }
}

# Without both numbers, the provider sends zero, and the API answers 429 to every request.
run "limits_each_route_by_default" {
  command = plan

  assert {
    condition = (
      one(aws_apigatewayv2_stage.this.default_route_settings).throttling_rate_limit == 1000 &&
      one(aws_apigatewayv2_stage.this.default_route_settings).throttling_burst_limit == 500
    )
    error_message = "Each route must be limited to 1000 requests a second, with bursts of 500, by default."
  }

  assert {
    condition     = length(aws_apigatewayv2_stage.this.route_settings) == 0
    error_message = "No route must have a limit of its own by default."
  }

  assert {
    condition     = !one(aws_apigatewayv2_stage.this.default_route_settings).detailed_metrics_enabled
    error_message = "No route must be measured on its own by default."
  }
}

run "sends_both_numbers_of_every_limit" {
  command = plan

  variables {
    throttling = { rate_limit = 2.5 }
    routes = {
      "GET /orders"  = { integration = "orders", authorization = "iam", throttling = { rate_limit = 5, burst_limit = 10 } }
      "POST /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  assert {
    condition = (
      one(aws_apigatewayv2_stage.this.default_route_settings).throttling_rate_limit == 2.5 &&
      one(aws_apigatewayv2_stage.this.default_route_settings).throttling_burst_limit == 500
    )
    error_message = "A limit given in part must keep the other number of the default."
  }

  assert {
    condition = (
      length(aws_apigatewayv2_stage.this.route_settings) == 1 &&
      one(aws_apigatewayv2_stage.this.route_settings).route_key == "GET /orders" &&
      one(aws_apigatewayv2_stage.this.route_settings).throttling_rate_limit == 5 &&
      one(aws_apigatewayv2_stage.this.route_settings).throttling_burst_limit == 10
    )
    error_message = "Only the route that asks for a limit must have one of its own, with both numbers."
  }
}

# A route with settings of its own takes none of the default ones.
run "measures_every_route_when_asked" {
  command = plan

  variables {
    detailed_metrics = true
    routes = {
      "GET /orders"  = { integration = "orders", authorization = "iam", throttling = { rate_limit = 5, burst_limit = 10 } }
      "POST /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  assert {
    condition = (
      one(aws_apigatewayv2_stage.this.default_route_settings).detailed_metrics_enabled &&
      one(aws_apigatewayv2_stage.this.route_settings).detailed_metrics_enabled
    )
    error_message = "Each route, with or without its own limit, must have its own metrics."
  }
}

# The format keeps out the path, the query string and the claims of the token, which may carry personal data.
run "logs_every_request_for_30_days_by_default" {
  command = plan

  override_resource {
    target          = aws_cloudwatch_log_group.this
    override_during = plan
    values = {
      arn = "arn:aws:logs:ca-central-1:123456789012:log-group:/aws/apigateway/shop"
    }
  }

  assert {
    condition     = length(aws_cloudwatch_log_group.this) == 1 && one(aws_cloudwatch_log_group.this).name == "/aws/apigateway/shop"
    error_message = "The log group of the API must be /aws/apigateway/<name>."
  }

  assert {
    condition     = one(aws_cloudwatch_log_group.this).retention_in_days == 30 && one(aws_cloudwatch_log_group.this).kms_key_id == null
    error_message = "The logs must be kept for 30 days, encrypted by CloudWatch, by default."
  }

  assert {
    condition     = one(aws_apigatewayv2_stage.this.access_log_settings).destination_arn == "arn:aws:logs:ca-central-1:123456789012:log-group:/aws/apigateway/shop"
    error_message = "The stage must write the access logs to the log group of the API."
  }

  assert {
    condition = jsondecode(one(aws_apigatewayv2_stage.this.access_log_settings).format) == {
      requestId               = "$context.requestId"
      sourceIp                = "$context.identity.sourceIp"
      requestTime             = "$context.requestTime"
      httpMethod              = "$context.httpMethod"
      routeKey                = "$context.routeKey"
      status                  = "$context.status"
      responseLength          = "$context.responseLength"
      responseLatency         = "$context.responseLatency"
      integrationLatency      = "$context.integrationLatency"
      integrationErrorMessage = "$context.integrationErrorMessage"
      authorizerError         = "$context.authorizer.error"
    }
    error_message = "The access logs must be in the format of the module."
  }
}

# Not in the real apply, as a boundary of security: the test role creates no KMS key, and reaches none
# of the account.
run "keeps_the_logs_as_asked" {
  command = plan

  variables {
    access_logs = {
      retention_in_days = 0
      kms_key_arn       = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555"
      format            = "$context.requestId $context.status"
    }
  }

  assert {
    condition = (
      one(aws_cloudwatch_log_group.this).retention_in_days == 0 &&
      one(aws_cloudwatch_log_group.this).kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555"
    )
    error_message = "The logs must be kept as long as asked, encrypted with the given key."
  }

  assert {
    condition     = one(aws_apigatewayv2_stage.this.access_log_settings).format == "$context.requestId $context.status"
    error_message = "The access logs must be in the given format."
  }
}

run "writes_no_log_when_turned_off" {
  command = plan

  variables {
    access_logs = { enabled = false }
  }

  assert {
    condition     = length(aws_cloudwatch_log_group.this) == 0 && length(aws_apigatewayv2_stage.this.access_log_settings) == 0
    error_message = "With the logs off, there must be no log group and nothing written by the stage."
  }
}

run "refuses_a_limit_of_zero_requests_a_second" {
  command = plan

  variables {
    throttling = { rate_limit = 0 }
  }

  expect_failures = [var.throttling]
}

run "refuses_a_burst_of_zero" {
  command = plan

  variables {
    throttling = { burst_limit = 0 }
  }

  expect_failures = [var.throttling]
}

run "refuses_a_retention_that_cloudwatch_does_not_have" {
  command = plan

  variables {
    access_logs = { retention_in_days = 10 }
  }

  expect_failures = [var.access_logs]
}

run "refuses_a_key_alias" {
  command = plan

  variables {
    access_logs = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:alias/logs" }
  }

  expect_failures = [var.access_logs]
}

run "refuses_a_format_without_the_request_id" {
  command = plan

  variables {
    access_logs = { format = "$context.status $context.routeKey" }
  }

  expect_failures = [var.access_logs]
}

run "takes_a_format_of_3_kb" {
  command = plan

  variables {
    access_logs = { format = "$context.requestId${join("", [for i in range(1018) : "abc"])}" }
  }

  assert {
    condition     = length(one(aws_apigatewayv2_stage.this.access_log_settings).format) == 3072
    error_message = "A format of 3 KB must be taken."
  }
}

run "refuses_a_format_of_more_than_3_kb" {
  command = plan

  variables {
    access_logs = { format = "$context.requestId${join("", [for i in range(1018) : "abc"])}x" }
  }

  expect_failures = [var.access_logs]
}
