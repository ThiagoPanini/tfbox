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
          MessageGroupId = "$context.authorizer.claims.sub"
        }
      }
    }
  }
  authorizers = {
    login = {
      jwt = {
        issuer        = "https://login.example.com"
        audience      = ["shop"]
        claims        = { tenant = "acme" }
        other_issuers = [{ issuer = "https://accounts.google.com", audience = ["shop-web"] }]
      }
    }
    own = {
      lambda = {
        arn                  = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer:live"
        identity_sources     = ["$request.header.x-token", "$request.querystring.tenant"]
        cache_ttl_in_seconds = 300
      }
    }
    token = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:token", type = "token", cache_ttl_in_seconds = 60 } }
    pool  = { cognito = { user_pool_arns = ["arn:aws:cognito-idp:ca-central-1:123456789012:userpool/ca-central-1_abc123"] } }
  }
  routes = {
    "POST /login"  = { integration = "queue", authorization = "login", scopes = ["orders/write"] }
    "POST /own"    = { integration = "queue", authorization = "own" }
    "POST /token"  = { integration = "queue", authorization = "token" }
    "POST /pool"   = { integration = "queue", authorization = "pool" }
    "POST /signed" = { integration = "queue", authorization = "iam" }
  }
}

run "asks_each_route_for_its_authorizer" {
  command = plan

  assert {
    condition = [for path in ["/login", "/own", "/token", "/pool"] : jsondecode(aws_api_gateway_rest_api_put.this.body).paths[path].post.security] == [
      [{ login = ["orders/write"] }],
      [{ own = [] }],
      [{ token = [] }],
      [{ pool = [] }],
    ]
    error_message = "Each route must name its authorizer, with the scopes it asks."
  }
}

run "checks_a_token_of_a_login_without_a_function" {
  command = plan

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).components.securitySchemes.login == {
      type                           = "apiKey"
      name                           = "Authorization"
      in                             = "header"
      "x-amazon-apigateway-authtype" = "jwt"
      "x-amazon-apigateway-authorizer" = {
        type = "jwt"
        jwtConfiguration = {
          issuers = [
            {
              issuer           = "https://login.example.com"
              audiences        = ["shop"]
              additionalClaims = [{ claimName = "tenant", format = "SINGLE_STRING", required = true, expectedValues = ["acme"] }]
            },
            { issuer = "https://accounts.google.com", audiences = ["shop-web"], additionalClaims = [] },
          ]
          defaultAlgorithms = ["RS256", "RS384", "RS512"]
        }
      }
    }
    error_message = "The token must be checked by issuer, audience, claims and algorithm."
  }
}

run "asks_a_function_of_the_caller_with_the_values_it_decides_by" {
  command = plan

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).components.securitySchemes.own["x-amazon-apigateway-authorizer"] == {
      type                         = "request"
      authorizerUri                = "arn:aws:apigateway:ca-central-1:lambda:path/2015-03-31/functions/arn:aws:lambda:ca-central-1:123456789012:function:authorizer:live/invocations"
      identitySource               = "method.request.header.x-token, method.request.querystring.tenant, context.httpMethod, context.path"
      authorizerResultTtlInSeconds = 300
    }
    error_message = "With a cache, a yes of one route must not be of another."
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).components.securitySchemes.token == {
      type                           = "apiKey"
      name                           = "Authorization"
      in                             = "header"
      "x-amazon-apigateway-authtype" = "custom"
      "x-amazon-apigateway-authorizer" = {
        type                         = "token"
        authorizerUri                = "arn:aws:apigateway:ca-central-1:lambda:path/2015-03-31/functions/arn:aws:lambda:ca-central-1:123456789012:function:token/invocations"
        identitySource               = "method.request.header.Authorization"
        authorizerResultTtlInSeconds = 60
      }
    }
    error_message = "A token authorizer must receive only the token."
  }

  assert {
    condition = (
      aws_lambda_permission.authorizer["own"].statement_id == "shop-a1b2c3d4e5-authorizer-own" &&
      aws_lambda_permission.authorizer["own"].principal == "apigateway.amazonaws.com" &&
      aws_lambda_permission.authorizer["own"].source_arn == "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5/authorizers/*" &&
      aws_lambda_permission.authorizer["own"].function_name == "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" &&
      aws_lambda_permission.authorizer["own"].qualifier == "live" &&
      keys(aws_lambda_permission.authorizer) == ["own", "token"]
    )
    error_message = "Each function must be allowed to authorize this API only."
  }
}

run "asks_a_token_of_a_user_pool" {
  command = plan

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).components.securitySchemes.pool == {
      type                             = "apiKey"
      name                             = "Authorization"
      in                               = "header"
      "x-amazon-apigateway-authtype"   = "cognito_user_pools"
      "x-amazon-apigateway-authorizer" = { type = "cognito_user_pools", providerARNs = ["arn:aws:cognito-idp:ca-central-1:123456789012:userpool/ca-central-1_abc123"] }
    }
    error_message = "The user pools must be the given ones."
  }
}

run "takes_a_claim_only_from_a_token_of_jwt" {
  command = plan

  assert {
    condition = (
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/login"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "replaceAll('^\"|\"$', \"\")") &&
      !strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/own"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "replaceAll('^\"|\"$', \"\")") &&
      !strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/signed"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "replaceAll('^\"|\"$', \"\")")
    )
    error_message = "Only the claim of a jwt comes as JSON: the quotes of another value must stay."
  }
}

run "keeps_the_answers_by_who_asks_in_each_kind_of_route" {
  command = plan

  variables {
    cache = {}
    integrations = {
      orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
    }
    authorizers = {
      login = { jwt = { issuer = "https://login.example.com", audience = ["shop"], identity_source = "$request.header.x-jwt" } }
      own   = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", identity_sources = ["$request.header.x-token"] } }
      pool  = { cognito = { user_pool_arns = ["arn:aws:cognito-idp:ca-central-1:123456789012:userpool/ca-central-1_abc123"] } }
    }
    routes = {
      "GET /login"  = { integration = "orders", authorization = "login", cache = { key_parameters = ["$request.querystring.page"] } }
      "GET /own"    = { integration = "orders", authorization = "own", cache = { key_parameters = [] } }
      "GET /pool"   = { integration = "orders", authorization = "pool", cache = { key_parameters = [] } }
      "GET /shared" = { integration = "orders", authorization = "login", cache = { key_parameters = [], shared = true } }
      "GET /open"   = { integration = "orders", authorization = "public", cache = { key_parameters = [] } }
    }
  }

  assert {
    condition = [for path in ["/login", "/own", "/pool", "/shared", "/open"] : jsondecode(aws_api_gateway_rest_api_put.this.body).paths[path].get["x-amazon-apigateway-integration"].cacheKeyParameters] == [
      ["method.request.querystring.page", "method.request.header.x-jwt"],
      ["method.request.header.x-token"],
      ["method.request.header.Authorization"],
      [],
      [],
    ]
    error_message = "A route that is not public nor shared must keep the answers of each caller apart."
  }

  assert {
    condition     = [for parameter in jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/own"].get.parameters : parameter.name] == ["x-token"]
    error_message = "What the answers are kept by must be declared."
  }
}

# What follows is refused at plan. Each run asks its routes for no authorizer, so that only the authorizers are wrong.
run "rejects_a_name_with_a_space" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { "my login" = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_an_authorizer_named_as_the_scheme_of_the_key" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { api_key = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_an_authorizer_of_two_kinds" {
  command = plan

  variables {
    routes = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = {
      login = {
        jwt     = { issuer = "https://login.example.com", audience = ["shop"] }
        cognito = { user_pool_arns = ["arn:aws:cognito-idp:ca-central-1:123456789012:userpool/ca-central-1_abc123"] }
      }
    }
  }

  expect_failures = [var.authorizers]
}

run "rejects_an_authorizer_of_no_kind" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = {} }
  }

  expect_failures = [var.authorizers]
}

run "rejects_an_issuer_without_https" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "http://login.example.com", audience = ["shop"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_an_issuer_with_a_query" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com?tenant=acme", audience = ["shop"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_an_issuer_with_a_fragment" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com#acme", audience = ["shop"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_another_issuer_without_https" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"], other_issuers = [{ issuer = "accounts.google.com", audience = ["shop"] }] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_an_empty_audience" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = [] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_an_empty_audience_of_another_issuer" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"], other_issuers = [{ issuer = "https://accounts.google.com", audience = [] }] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_101_values_of_audience" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = [for i in range(101) : "shop-${i}"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_11_issuers" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"], other_issuers = [for i in range(10) : { issuer = "https://login${i}.example.com", audience = ["shop"] }] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_11_claims" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"], claims = { for i in range(11) : "claim${i}" => "a" } } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_claim_that_aws_checks_by_itself" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"], other_issuers = [{ issuer = "https://accounts.google.com", audience = ["shop"], claims = { scope = "orders" } }] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_claim_without_a_value" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"], claims = { tenant = null } } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_no_algorithm" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"], algorithms = [] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_an_algorithm_of_a_shared_secret" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"], algorithms = ["RS256", "HS256"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_token_outside_a_header" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"], identity_source = "$request.querystring.token" } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_an_arn_that_is_no_function" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:iam::123456789012:role/authorizer" } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_the_latest_qualifier" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer:$LATEST" } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_type_that_a_rest_api_does_not_have" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", type = "simple" } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_negative_time_to_keep_an_answer" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", cache_ttl_in_seconds = -1 } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_more_than_an_hour_to_keep_an_answer" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", cache_ttl_in_seconds = 3601 } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_fraction_of_a_second_to_keep_an_answer" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", cache_ttl_in_seconds = 1.5 } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_source_of_a_form_of_aws" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", identity_sources = ["method.request.header.Authorization"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_source_of_the_body" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", identity_sources = ["$request.body.token"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_cache_that_does_not_see_the_caller" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", cache_ttl_in_seconds = 60, identity_sources = ["$context.httpMethod", "$context.resourcePath"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_cache_that_only_sees_the_method_and_the_path" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", cache_ttl_in_seconds = 60, identity_sources = ["$context.httpMethod", "$context.path"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_two_sources_of_a_token" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", type = "token", identity_sources = ["$request.header.x-token", "$request.header.x-other"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_token_outside_a_header_of_the_function" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", type = "token", identity_sources = ["$request.querystring.token"] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_the_event_of_format_2" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", payload_format_version = "2.0" } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_simple_answer" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", simple_responses = true } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_a_key_too_long_for_the_permission_of_its_function" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { (join("", [for i in range(73) : "a"])) = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } } }
  }

  expect_failures = [var.authorizers]
}

# A function of another account or region is left out of the apply of the examples as a security boundary: the role of
# the tests reaches no other account, and the tests run in one region. The API is the one of another account here, so
# that the example ARNs keep the account of the documentation of AWS.
run "asks_no_permission_for_a_function_that_the_owner_lets_in" {
  command = plan

  override_resource {
    target          = aws_api_gateway_rest_api.this
    override_during = plan
    values = {
      id            = "a1b2c3d4e5"
      region        = "ca-central-1"
      execution_arn = "arn:aws:execute-api:ca-central-1:another-account:a1b2c3d4e5"
    }
  }

  variables {
    routes      = { "POST /own" = { integration = "queue", authorization = "own" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer", permission = false } } }
  }

  assert {
    condition = (
      length(aws_lambda_permission.authorizer) == 0 &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).components.securitySchemes.own["x-amazon-apigateway-authorizer"].authorizerUri, "arn:aws:lambda:ca-central-1:123456789012:function:authorizer")
    )
    error_message = "A function of another account is asked by its ARN, and its owner lets the API in."
  }
}

run "rejects_to_let_the_api_into_a_function_of_another_account" {
  command = plan

  override_resource {
    target          = aws_api_gateway_rest_api.this
    override_during = plan
    values = {
      id            = "a1b2c3d4e5"
      region        = "ca-central-1"
      execution_arn = "arn:aws:execute-api:ca-central-1:another-account:a1b2c3d4e5"
    }
  }

  variables {
    routes      = { "POST /own" = { integration = "queue", authorization = "own" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } } }
  }

  expect_failures = [aws_lambda_permission.authorizer]
}

run "rejects_to_let_the_api_into_a_function_of_another_region" {
  command = plan

  variables {
    routes      = { "POST /own" = { integration = "queue", authorization = "own" } }
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:us-east-1:123456789012:function:authorizer" } } }
  }

  expect_failures = [aws_lambda_permission.authorizer]
}

run "rejects_a_cognito_without_a_user_pool" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { pool = { cognito = { user_pool_arns = [] } } }
  }

  expect_failures = [var.authorizers]
}

run "rejects_an_arn_that_is_no_user_pool" {
  command = plan

  variables {
    routes      = { "POST /signed" = { integration = "queue", authorization = "iam" } }
    authorizers = { pool = { cognito = { user_pool_arns = ["us-east-1_abc123"] } } }
  }

  expect_failures = [var.authorizers]
}
