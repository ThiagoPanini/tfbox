mock_provider "aws" {}

variables {
  name = "shop"
  integrations = {
    orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
  }
  authorizers = {
    login = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
  }
  routes = {
    "GET /orders" = { integration = "orders", authorization = "login" }
  }
}

run "validates_the_login_token_of_a_route" {
  command = plan

  override_resource {
    target          = aws_apigatewayv2_authorizer.this
    override_during = plan
    values          = { id = "au1" }
  }

  assert {
    condition = (
      aws_apigatewayv2_authorizer.this["login"].authorizer_type == "JWT" &&
      one(aws_apigatewayv2_authorizer.this["login"].jwt_configuration).issuer == "https://login.example.com" &&
      one(aws_apigatewayv2_authorizer.this["login"].jwt_configuration).audience == toset(["shop"]) &&
      aws_apigatewayv2_authorizer.this["login"].identity_sources == toset(["$request.header.Authorization"])
    )
    error_message = "The authorizer must check the token of the Authorization header against the issuer and the audience."
  }

  assert {
    condition     = aws_apigatewayv2_authorizer.this["login"].name == "shop-login"
    error_message = "The authorizer must be named after the API and its key."
  }

  assert {
    condition     = aws_apigatewayv2_route.this["GET /orders"].authorization_type == "JWT" && aws_apigatewayv2_route.this["GET /orders"].authorizer_id == "au1"
    error_message = "The route must ask the token its authorizer."
  }

  assert {
    condition     = output.authorizer_ids == { login = "au1" }
    error_message = "The ID of each authorizer must be an output, for routes written outside."
  }
}

run "reads_the_token_where_identity_source_says" {
  command = plan

  variables {
    authorizers = {
      login = { jwt = { issuer = "https://login.example.com", audience = ["shop"], identity_source = "$request.header.x-token" } }
    }
  }

  assert {
    condition     = aws_apigatewayv2_authorizer.this["login"].identity_sources == toset(["$request.header.x-token"])
    error_message = "The authorizer must read the token where identity_source says."
  }
}

run "asks_the_token_for_the_scopes_of_its_route" {
  command = plan

  variables {
    routes = {
      "GET /orders"  = { integration = "orders", authorization = "login", scopes = ["orders/read", "orders/admin"] }
      "POST /orders" = { integration = "orders", authorization = "login" }
    }
  }

  assert {
    condition     = aws_apigatewayv2_route.this["GET /orders"].authorization_scopes == toset(["orders/read", "orders/admin"])
    error_message = "The route must ask the token for its scopes."
  }

  assert {
    condition     = length(aws_apigatewayv2_route.this["POST /orders"].authorization_scopes) == 0
    error_message = "A route without scopes must ask the token for none."
  }
}

run "asks_a_function_of_your_own_about_each_request" {
  command = plan

  variables {
    authorizers = {
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "company" }
    }
  }

  override_resource {
    target          = aws_apigatewayv2_api.this
    override_during = plan
    values = {
      arn           = "arn:aws:apigateway:ca-central-1::/apis/a1b2c3d4e5"
      execution_arn = "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5"
    }
  }

  override_resource {
    target          = aws_apigatewayv2_authorizer.this
    override_during = plan
    values          = { id = "au1" }
  }

  assert {
    condition = (
      aws_apigatewayv2_authorizer.this["company"].authorizer_type == "REQUEST" &&
      aws_apigatewayv2_authorizer.this["company"].authorizer_uri == "arn:aws:apigateway:ca-central-1:lambda:path/2015-03-31/functions/arn:aws:lambda:ca-central-1:123456789012:function:authorizer/invocations" &&
      length(aws_apigatewayv2_authorizer.this["company"].jwt_configuration) == 0
    )
    error_message = "The authorizer must invoke the function."
  }

  assert {
    condition = (
      aws_apigatewayv2_authorizer.this["company"].authorizer_payload_format_version == "2.0" &&
      aws_apigatewayv2_authorizer.this["company"].enable_simple_responses &&
      aws_apigatewayv2_authorizer.this["company"].identity_sources == toset(["$request.header.Authorization"])
    )
    error_message = "By default the function must receive the events of format 2.0 and the Authorization header, and answer yes or no."
  }

  # The provider would keep the answers for 300 seconds if no time is sent.
  assert {
    condition     = aws_apigatewayv2_authorizer.this["company"].authorizer_result_ttl_in_seconds == 0
    error_message = "No answer of the function may be kept by default."
  }

  assert {
    condition     = aws_apigatewayv2_route.this["GET /orders"].authorization_type == "CUSTOM" && aws_apigatewayv2_route.this["GET /orders"].authorizer_id == "au1"
    error_message = "The route must ask its function authorizer."
  }
}

# The API may only invoke it as the authorizer of its own routes, and not as the function of one.
run "lets_the_api_invoke_the_function_as_that_authorizer" {
  command = plan

  variables {
    authorizers = {
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
      partner = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer:live" } }
      other   = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:other", permission = false } }
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
    }
    routes = {
      "GET /orders"   = { integration = "orders", authorization = "company" }
      "GET /partners" = { integration = "orders", authorization = "partner" }
    }
  }

  override_resource {
    target          = aws_apigatewayv2_api.this
    override_during = plan
    values = {
      id            = "a1b2c3d4e5"
      arn           = "arn:aws:apigateway:ca-central-1::/apis/a1b2c3d4e5"
      execution_arn = "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5"
    }
  }

  override_resource {
    target          = aws_apigatewayv2_authorizer.this
    override_during = plan
    values          = { id = "au1" }
  }

  assert {
    condition     = tolist(keys(aws_lambda_permission.authorizer)) == tolist(["company", "partner"])
    error_message = "Each authorizer of a function must have a permission, unless it is turned off."
  }

  assert {
    condition = (
      aws_lambda_permission.authorizer["company"].action == "lambda:InvokeFunction" &&
      aws_lambda_permission.authorizer["company"].principal == "apigateway.amazonaws.com" &&
      aws_lambda_permission.authorizer["company"].source_arn == "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5/authorizers/au1"
    )
    error_message = "Only this authorizer must be let invoke the function."
  }

  assert {
    condition     = aws_lambda_permission.authorizer["company"].statement_id == "shop-a1b2c3d4e5-authorizer-company"
    error_message = "The statement must be named after the API and the authorizer."
  }

  assert {
    condition = (
      aws_lambda_permission.authorizer["company"].function_name == "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" &&
      aws_lambda_permission.authorizer["company"].qualifier == null &&
      aws_lambda_permission.authorizer["partner"].function_name == "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" &&
      aws_lambda_permission.authorizer["partner"].qualifier == "live"
    )
    error_message = "The ARN of an alias must be split in the function and the qualifier."
  }

  assert {
    condition     = strcontains(aws_apigatewayv2_authorizer.this["partner"].authorizer_uri, ":function:authorizer:live/invocations")
    error_message = "The authorizer must invoke the alias."
  }
}

# With the route in the key of the cache, a yes to one route is not a yes to the others.
run "keeps_each_answer_of_the_function_for_its_route" {
  command = plan

  variables {
    authorizers = {
      company = {
        lambda = {
          arn                  = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer"
          identity_sources     = ["$request.header.x-api-key"]
          cache_ttl_in_seconds = 3600
        }
      }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "company" }
    }
  }

  assert {
    condition = (
      aws_apigatewayv2_authorizer.this["company"].authorizer_result_ttl_in_seconds == 3600 &&
      aws_apigatewayv2_authorizer.this["company"].identity_sources == toset(["$context.routeKey", "$request.header.x-api-key"])
    )
    error_message = "A kept answer must be the one of the route, besides the identity of the caller."
  }
}

run "takes_a_function_that_answers_with_an_iam_policy" {
  command = plan

  variables {
    authorizers = {
      company = {
        lambda = {
          arn                    = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer"
          payload_format_version = "1.0"
          simple_responses       = false
        }
      }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "company" }
    }
  }

  assert {
    condition = (
      aws_apigatewayv2_authorizer.this["company"].authorizer_payload_format_version == "1.0" &&
      !aws_apigatewayv2_authorizer.this["company"].enable_simple_responses
    )
    error_message = "The authorizer must take the format and the response of the function."
  }
}

# The whole lambda-function module goes in `lambda`: what the module does not take is left out.
run "warns_when_the_function_may_run_longer_than_the_10_seconds_of_an_authorizer" {
  command = plan

  variables {
    authorizers = {
      company = {
        lambda = {
          name     = "authorizer"
          arn      = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer"
          role_arn = "arn:aws:iam::123456789012:role/authorizer"
          timeout  = 11
        }
      }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "company" }
    }
  }

  expect_failures = [check.authorizer_timeout]
}

run "does_not_warn_of_a_function_of_10_seconds" {
  command = plan

  variables {
    authorizers = {
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", timeout = 10 } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "company" }
    }
  }
}

run "refuses_an_authorizer_key_with_other_characters" {
  command = plan

  variables {
    authorizers = {
      "company.v1" = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

run "refuses_an_authorizer_called_public" {
  command = plan

  variables {
    authorizers = {
      public = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

run "refuses_an_authorizer_called_iam" {
  command = plan

  variables {
    authorizers = {
      iam = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

run "refuses_an_authorizer_of_no_kind" {
  command = plan

  variables {
    authorizers = {
      login = {}
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

run "refuses_an_authorizer_of_both_kinds" {
  command = plan

  variables {
    authorizers = {
      login = {
        jwt    = { issuer = "https://login.example.com", audience = ["shop"] }
        lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" }
      }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

run "refuses_an_issuer_without_https" {
  command = plan

  variables {
    authorizers = {
      login = { jwt = { issuer = "http://login.example.com", audience = ["shop"] } }
    }
  }

  expect_failures = [var.authorizers]
}

# Without an audience, a token issued for anyone would do.
run "refuses_a_jwt_authorizer_without_an_audience" {
  command = plan

  variables {
    authorizers = {
      login = { jwt = { issuer = "https://login.example.com", audience = [] } }
    }
  }

  expect_failures = [var.authorizers]
}

run "refuses_an_authorizer_arn_that_is_not_of_a_function" {
  command = plan

  variables {
    authorizers = {
      company = { lambda = { arn = "arn:aws:iam::123456789012:role/authorizer" } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

run "takes_an_authorizer_key_that_fills_the_statement_id" {
  command = plan

  variables {
    authorizers = {
      "company-0123456789012345678901234567890123456789012345678901234567890123" = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }
}

run "refuses_an_authorizer_key_that_overflows_the_statement_id" {
  command = plan

  variables {
    authorizers = {
      "company-01234567890123456789012345678901234567890123456789012345678901234" = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

run "refuses_answers_kept_for_more_than_an_hour" {
  command = plan

  variables {
    authorizers = {
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", cache_ttl_in_seconds = 3601 } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

run "refuses_answers_kept_for_a_negative_time" {
  command = plan

  variables {
    authorizers = {
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", cache_ttl_in_seconds = -1 } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

run "refuses_answers_kept_for_a_fraction_of_a_second" {
  command = plan

  variables {
    authorizers = {
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", cache_ttl_in_seconds = 1.5 } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

run "refuses_to_keep_answers_without_identity_sources" {
  command = plan

  variables {
    authorizers = {
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", cache_ttl_in_seconds = 60, identity_sources = [] } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

# The route alone does not tell who calls it, so the answer to one caller would be the one to all.
run "refuses_to_keep_answers_by_the_route_alone" {
  command = plan

  variables {
    authorizers = {
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", cache_ttl_in_seconds = 60, identity_sources = ["$context.routeKey"] } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

run "refuses_a_simple_response_of_format_1" {
  command = plan

  variables {
    authorizers = {
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", payload_format_version = "1.0" } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}

run "refuses_a_route_of_an_authorizer_that_authorizers_does_not_have" {
  command = plan

  variables {
    routes = {
      "GET /orders" = { integration = "orders", authorization = "logn" }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_scopes_on_an_iam_route" {
  command = plan

  variables {
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam", scopes = ["orders/read"] }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_scopes_on_a_route_of_a_function_authorizer" {
  command = plan

  variables {
    authorizers = {
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "company", scopes = ["orders/read"] }
    }
  }

  expect_failures = [var.routes]
}

run "refuses_the_arn_of_latest_by_name_in_an_authorizer" {
  command = plan

  variables {
    authorizers = {
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer:$LATEST" } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.authorizers]
}
