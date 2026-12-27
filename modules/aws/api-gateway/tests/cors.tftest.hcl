mock_provider "aws" {}

variables {
  name = "shop"
  integrations = {
    orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
  }
  routes = {
    "GET /orders" = { integration = "orders", authorization = "iam" }
  }
  cors = {
    allow_origins = ["https://shop.example.com"]
  }
}

run "answers_the_browser_for_the_given_origins" {
  command = plan

  variables {
    cors = {
      allow_origins      = ["https://shop.example.com", "https://admin.example.com"]
      allow_methods      = ["GET", "POST"]
      allow_headers      = ["authorization", "content-type"]
      expose_headers     = ["x-request-id"]
      max_age_in_seconds = 300
      allow_credentials  = true
    }
  }

  assert {
    condition = (
      one(aws_apigatewayv2_api.this.cors_configuration).allow_origins == toset(["https://shop.example.com", "https://admin.example.com"]) &&
      one(aws_apigatewayv2_api.this.cors_configuration).allow_methods == toset(["GET", "POST"]) &&
      one(aws_apigatewayv2_api.this.cors_configuration).allow_headers == toset(["authorization", "content-type"]) &&
      one(aws_apigatewayv2_api.this.cors_configuration).expose_headers == toset(["x-request-id"]) &&
      one(aws_apigatewayv2_api.this.cors_configuration).max_age == 300 &&
      one(aws_apigatewayv2_api.this.cors_configuration).allow_credentials
    )
    error_message = "The API must answer the browser with what cors says."
  }
}

run "sends_no_credentials_by_default" {
  command = plan

  assert {
    condition     = !one(aws_apigatewayv2_api.this.cors_configuration).allow_credentials
    error_message = "A browser must send no credentials by default."
  }
}

run "lets_no_other_origin_in_by_default" {
  command = plan

  variables {
    cors = null
  }

  assert {
    condition     = length(aws_apigatewayv2_api.this.cors_configuration) == 0
    error_message = "Without cors, the API must answer no preflight."
  }
}

run "takes_any_origin_without_credentials" {
  command = plan

  variables {
    cors = { allow_origins = ["*"] }
  }
}

# A $default route takes the OPTIONS request of the browser too, so a public OPTIONS route must take
# the preflight first.
run "takes_a_protected_default_route_with_a_public_preflight" {
  command = plan

  variables {
    routes = {
      "$default"          = { integration = "orders", authorization = "iam" }
      "OPTIONS /{proxy+}" = { integration = "orders", authorization = "public" }
    }
  }

  assert {
    condition     = aws_apigatewayv2_route.this["OPTIONS /{proxy+}"].authorization_type == "NONE"
    error_message = "The preflight must be open."
  }
}

run "takes_a_public_default_route" {
  command = plan

  variables {
    routes = {
      "$default" = { integration = "orders", authorization = "public" }
    }
  }
}

run "asks_for_no_preflight_route_without_cors" {
  command = plan

  variables {
    cors = null
    routes = {
      "$default" = { integration = "orders", authorization = "iam" }
    }
  }
}

run "refuses_a_protected_default_route_without_a_preflight_route" {
  command = plan

  variables {
    routes = {
      "$default" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_a_protected_default_route_with_another_public_route" {
  command = plan

  variables {
    routes = {
      "$default"    = { integration = "orders", authorization = "iam" }
      "GET /health" = { integration = "orders", authorization = "public" }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_a_preflight_route_that_is_protected" {
  command = plan

  variables {
    routes = {
      "$default"          = { integration = "orders", authorization = "iam" }
      "OPTIONS /{proxy+}" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_cors_without_an_origin" {
  command = plan

  variables {
    cors = { allow_origins = [] }
  }

  expect_failures = [var.cors]
}

run "refuses_origins_without_a_value" {
  command = plan

  variables {
    cors = { allow_origins = null }
  }

  expect_failures = [var.cors]
}

# A browser never sends credentials to an answer that lets any origin in, and AWS refuses the two.
run "refuses_credentials_from_any_origin" {
  command = plan

  variables {
    cors = { allow_origins = ["*"], allow_credentials = true }
  }

  expect_failures = [var.cors]
}
