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
      identitySource               = "method.request.header.x-token, method.request.querystring.tenant, context.httpMethod, context.resourcePath"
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
