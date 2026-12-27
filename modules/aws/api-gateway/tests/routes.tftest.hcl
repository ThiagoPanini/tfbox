mock_provider "aws" {}

variables {
  name = "shop"
  integrations = {
    orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
  }
  routes = {
    "GET /orders" = { integration = "orders", authorization = "iam" }
  }
}

run "sends_a_route_to_its_function" {
  command = plan

  override_resource {
    target          = aws_apigatewayv2_api.this
    override_during = plan
    values = {
      id            = "a1b2c3d4e5"
      execution_arn = "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5"
    }
  }

  override_resource {
    target          = aws_apigatewayv2_integration.this
    override_during = plan
    values = {
      id = "1a2b3c4"
    }
  }

  assert {
    condition     = tolist(keys(aws_apigatewayv2_route.this)) == tolist(["GET /orders"]) && aws_apigatewayv2_route.this["GET /orders"].route_key == "GET /orders"
    error_message = "The API must have exactly the given routes."
  }

  assert {
    condition     = aws_apigatewayv2_route.this["GET /orders"].api_id == "a1b2c3d4e5" && aws_apigatewayv2_route.this["GET /orders"].target == "integrations/1a2b3c4"
    error_message = "The route must go to its integration."
  }

  assert {
    condition = (
      aws_apigatewayv2_integration.this["GET /orders"].integration_type == "AWS_PROXY" &&
      aws_apigatewayv2_integration.this["GET /orders"].integration_method == "POST" &&
      aws_apigatewayv2_integration.this["GET /orders"].integration_uri == "arn:aws:lambda:ca-central-1:123456789012:function:orders"
    )
    error_message = "The integration must invoke the function with a POST, whatever the method of the route."
  }

  assert {
    condition     = aws_apigatewayv2_integration.this["GET /orders"].payload_format_version == "2.0"
    error_message = "The function must receive the events of format 2.0 by default."
  }

  assert {
    condition     = aws_apigatewayv2_integration.this["GET /orders"].timeout_milliseconds == 30000
    error_message = "The API must wait 30 seconds for the answer by default."
  }
}

run "lets_only_signed_requests_into_an_iam_route" {
  command = plan

  assert {
    condition     = aws_apigatewayv2_route.this["GET /orders"].authorization_type == "AWS_IAM"
    error_message = "An iam route must ask for the signature of AWS."
  }
}

run "lets_anyone_into_a_public_route" {
  command = plan

  variables {
    routes = {
      "GET /health" = { integration = "orders", authorization = "public" }
    }
  }

  assert {
    condition     = aws_apigatewayv2_route.this["GET /health"].authorization_type == "NONE"
    error_message = "A public route must ask for no authorization."
  }
}

run "copies_the_named_integration_for_each_route" {
  command = plan

  variables {
    integrations = {
      orders  = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
      reports = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:reports", payload_format_version = "1.0" }, timeout_in_seconds = 0.05 }
    }
    routes = {
      "GET /orders"        = { integration = "orders", authorization = "iam" }
      "POST /orders"       = { integration = "orders", authorization = "iam" }
      "ANY /reports/{id+}" = { integration = "reports", authorization = "iam" }
      "$default"           = { integration = "orders", authorization = "iam" }
    }
  }

  assert {
    condition = {
      for key, integration in aws_apigatewayv2_integration.this : key => integration.integration_uri
      } == {
      "GET /orders"        = "arn:aws:lambda:ca-central-1:123456789012:function:orders"
      "POST /orders"       = "arn:aws:lambda:ca-central-1:123456789012:function:orders"
      "ANY /reports/{id+}" = "arn:aws:lambda:ca-central-1:123456789012:function:reports"
      "$default"           = "arn:aws:lambda:ca-central-1:123456789012:function:orders"
    }
    error_message = "Each route must have an integration of its own, with the destination it names."
  }

  assert {
    condition = (
      aws_apigatewayv2_integration.this["ANY /reports/{id+}"].timeout_milliseconds == 50 &&
      aws_apigatewayv2_integration.this["ANY /reports/{id+}"].payload_format_version == "1.0" &&
      aws_apigatewayv2_integration.this["GET /orders"].timeout_milliseconds == 30000
    )
    error_message = "Each integration must carry the timeout and the event format of its destination."
  }

  assert {
    condition     = aws_apigatewayv2_route.this["$default"].route_key == "$default"
    error_message = "A $default route must be a route like the others."
  }
}

# 0.063 seconds times 1000 is not exactly 63 for Terraform, and the provider refuses what is not a whole number.
run "sends_the_timeout_in_whole_milliseconds" {
  command = plan

  variables {
    integrations = {
      orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" }, timeout_in_seconds = 0.063 }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  assert {
    condition     = aws_apigatewayv2_integration.this["GET /orders"].timeout_milliseconds == 63
    error_message = "The timeout must reach AWS as a whole number of milliseconds."
  }
}

run "takes_every_method_and_path_parameters" {
  command = plan

  variables {
    routes = {
      "ANY /"                  = { integration = "orders", authorization = "iam" }
      "DELETE /orders/{id}"    = { integration = "orders", authorization = "iam" }
      "GET /orders/{id}/items" = { integration = "orders", authorization = "iam" }
      "HEAD /orders"           = { integration = "orders", authorization = "iam" }
      "OPTIONS /{proxy+}"      = { integration = "orders", authorization = "public" }
      "PATCH /orders/{id}"     = { integration = "orders", authorization = "iam" }
      "POST /orders"           = { integration = "orders", authorization = "iam" }
      "PUT /orders/{id}"       = { integration = "orders", authorization = "iam" }
    }
  }

  assert {
    condition     = length(aws_apigatewayv2_route.this) == 8
    error_message = "Every method and path must make a route."
  }
}

run "refuses_a_route_without_a_method" {
  command = plan

  variables {
    routes = {
      "/orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_a_method_in_lowercase" {
  command = plan

  variables {
    routes = {
      "get /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_a_path_that_does_not_start_with_a_slash" {
  command = plan

  variables {
    routes = {
      "GET orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_a_destination_that_integrations_does_not_have" {
  command = plan

  variables {
    routes = {
      "GET /orders" = { integration = "order", authorization = "iam" }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_an_authorization_that_is_neither_public_nor_iam" {
  command = plan

  variables {
    routes = {
      "GET /orders" = { integration = "orders", authorization = "none" }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_a_route_that_does_not_say_who_may_call_it" {
  command = plan

  variables {
    routes = {
      "GET /orders" = { integration = "orders", authorization = null }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_a_route_limit_of_zero_requests_a_second" {
  command = plan

  variables {
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam", throttling = { rate_limit = 0, burst_limit = 10 } }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_a_route_burst_of_zero" {
  command = plan

  variables {
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam", throttling = { rate_limit = 5, burst_limit = 0 } }
    }
  }

  expect_failures = [var.routes]
}
