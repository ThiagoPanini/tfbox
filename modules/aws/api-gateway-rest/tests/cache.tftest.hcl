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
  name  = "shop"
  cache = {}
  integrations = {
    orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
    export = {
      lambda             = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:export" }
      response_streaming = true
    }
  }
  authorizers = {
    login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
    pool    = { cognito = { user_pool_arns = ["arn:aws:cognito-idp:ca-central-1:123456789012:userpool/ca-central-1_abc123"] } }
    network = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:network", identity_sources = ["$context.identity.sourceIp"] } }
  }
  routes = {
    "GET /orders" = { integration = "orders", authorization = "public", cache = { key_parameters = [] } }
  }
}

run "takes_every_size_of_the_cache" {
  command = plan

  variables {
    cache = { size_in_gb = 237 }
  }

  assert {
    condition     = aws_api_gateway_stage.this.cache_cluster_size == "237"
    error_message = "The size of the cache must reach the stage as AWS writes it."
  }
}

# A lambda authorizer that reads no value of the request gives no way to keep the answers apart.
run "shares_the_answers_of_a_caller_that_the_cache_cannot_tell_apart" {
  command = plan

  variables {
    routes = {
      "GET /network" = { integration = "orders", authorization = "network", cache = { key_parameters = [], shared = true } }
    }
  }

  assert {
    condition     = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/network"].get["x-amazon-apigateway-integration"].cacheKeyParameters == []
    error_message = "A shared cache must not keep the answers by who asks."
  }
}

run "takes_the_longest_time_to_keep_an_answer" {
  command = plan

  variables {
    routes = {
      "GET /orders" = { integration = "orders", authorization = "public", cache = { ttl_in_seconds = 3600, key_parameters = ["$request.header.Accept", "$request.path.id"] } }
    }
  }

  assert {
    condition     = aws_api_gateway_method_settings.route["GET /orders"].settings[0].cache_ttl_in_seconds == 3600
    error_message = "The answers must be kept for the time of the route."
  }
}

run "rejects_a_size_that_aws_does_not_have" {
  command = plan

  variables {
    cache = { size_in_gb = 1 }
  }

  expect_failures = [var.cache]
}

run "rejects_a_cache_that_no_route_asks_for" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "orders", authorization = "public" } }
  }

  expect_failures = [var.cache]
}

run "rejects_a_route_with_a_cache_in_an_api_without_one" {
  command = plan

  variables {
    cache = null
  }

  expect_failures = [var.cache]
}

run "rejects_a_time_of_zero_to_keep_an_answer" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "orders", authorization = "public", cache = { ttl_in_seconds = 0, key_parameters = [] } } }
  }

  expect_failures = [var.routes]
}

run "rejects_more_than_an_hour_in_the_cache" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "orders", authorization = "public", cache = { ttl_in_seconds = 3601, key_parameters = [] } } }
  }

  expect_failures = [var.routes]
}

run "rejects_a_fraction_of_a_second_in_the_cache" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "orders", authorization = "public", cache = { ttl_in_seconds = 1.5, key_parameters = [] } } }
  }

  expect_failures = [var.routes]
}

# The key of the cache does not see the body.
run "rejects_a_cache_on_a_route_that_is_not_get" {
  command = plan

  variables {
    routes = { "POST /orders" = { integration = "orders", authorization = "public", cache = { key_parameters = [] } } }
  }

  expect_failures = [var.routes]
}

run "rejects_a_cache_on_any" {
  command = plan

  variables {
    routes = { "ANY /orders" = { integration = "orders", authorization = "public", cache = { key_parameters = [] } } }
  }

  expect_failures = [var.routes]
}

run "rejects_a_cache_of_an_answer_that_goes_out_in_parts" {
  command = plan

  variables {
    routes = { "GET /export" = { integration = "export", authorization = "public", cache = { key_parameters = [] } } }
  }

  expect_failures = [var.routes]
}

run "rejects_a_cache_by_caller_that_cannot_tell_callers_apart" {
  command = plan

  variables {
    routes = { "GET /network" = { integration = "orders", authorization = "network", cache = { key_parameters = [] } } }
  }

  expect_failures = [var.routes]
}

# A source that is no value of the request would be left out of the key, with what it tells of the caller.
run "rejects_a_cache_that_would_leave_a_source_of_the_caller_out_of_the_key" {
  command = plan

  variables {
    authorizers = { tenant = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:tenant", identity_sources = ["$request.header.x-tenant", "$context.identity.clientCert.subjectDN"] } } }
    routes      = { "GET /orders" = { integration = "orders", authorization = "tenant", cache = { key_parameters = [] } } }
  }

  expect_failures = [var.routes]
}

run "rejects_a_cache_behind_an_authorizer_with_no_source" {
  command = plan

  variables {
    authorizers = { tenant = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:tenant", identity_sources = [] } } }
    routes      = { "GET /orders" = { integration = "orders", authorization = "tenant", cache = { key_parameters = [] } } }
  }

  expect_failures = [var.routes]
}

run "rejects_a_key_of_the_cache_that_is_no_value_of_the_request" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "orders", authorization = "public", cache = { key_parameters = ["$context.identity.sourceIp"] } } }
  }

  expect_failures = [var.routes]
}

run "rejects_a_route_cache_without_its_key" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "orders", authorization = "public", cache = { key_parameters = null } } }
  }

  expect_failures = [var.routes]
}

# The cache of an operation of a contract keeps its answers as the one of a route does. An annotated one has its own key.
run "keeps_the_answers_of_the_operations_of_a_contract" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi = "3.0.1"
        components = {
          securitySchemes = {
            partner_key = { type = "apiKey", in = "header", name = "x-api-key" }
          }
        }
        paths = {
          "/mine"   = { get = { operationId = "mine", security = [{ login = [] }, { partner_key = [] }] } }
          "/signed" = { get = { security = [{ iam = [] }] } }
          "/old"    = { get = { security = [], "x-amazon-apigateway-integration" = { type = "mock" } } }
        }
      })
      operations = {
        mine          = { cache = { key_parameters = ["$request.querystring.page"] } }
        "GET /signed" = { cache = { key_parameters = [], shared = true } }
        "GET /old"    = { cache = { key_parameters = [], shared = true } }
      }
    }
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/mine"].get["x-amazon-apigateway-integration"].cacheKeyParameters == ["method.request.querystring.page", "method.request.header.Authorization"] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/signed"].get["x-amazon-apigateway-integration"].cacheKeyParameters == [] &&
      aws_api_gateway_method_settings.route["mine"].settings[0].caching_enabled &&
      aws_api_gateway_method_settings.route["GET /old"].settings[0].caching_enabled
    )
    error_message = "Each operation with a cache must keep its answers, by who asks unless shared."
  }
}

run "rejects_a_cache_on_an_operation_that_is_not_get" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { post = { security = [] } } } })
      operations  = { "POST /a" = { cache = { key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_time_of_zero_of_an_operation" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [] } } } })
      operations  = { "GET /a" = { cache = { ttl_in_seconds = 0, key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_more_than_an_hour_of_an_operation" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [] } } } })
      operations  = { "GET /a" = { cache = { ttl_in_seconds = 3601, key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_fraction_of_a_second_of_an_operation" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [] } } } })
      operations  = { "GET /a" = { cache = { ttl_in_seconds = 1.5, key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_key_of_an_operation_that_is_no_value_of_the_request" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [] } } } })
      operations  = { "GET /a" = { cache = { key_parameters = ["$request.body.id"] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_an_operation_cache_without_its_key" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [] } } } })
      operations  = { "GET /a" = { cache = { key_parameters = null } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_cache_of_a_streamed_operation" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [] } } } })
      operations  = { "GET /a" = { integration = "export", cache = { key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_cache_by_caller_on_an_operation_of_iam" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [{ iam = [] }] } } } })
      operations  = { "GET /a" = { cache = { key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_cache_behind_an_authorizer_that_reads_no_request" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [{ network = [] }] } } } })
      operations  = { "GET /a" = { cache = { key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_an_operation_cache_that_would_leave_a_source_of_the_caller_out_of_the_key" {
  command = plan

  variables {
    authorizers = { tenant = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:tenant", identity_sources = ["$request.header.x-tenant", "$context.identity.clientCert.subjectDN"] } } }
    routes      = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [{ tenant = [] }] } } } })
      operations  = { "GET /a" = { cache = { key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_an_operation_cache_behind_an_authorizer_with_no_source" {
  command = plan

  variables {
    authorizers = { tenant = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:tenant", identity_sources = [] } } }
    routes      = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [{ tenant = [] }] } } } })
      operations  = { "GET /a" = { cache = { key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_cache_behind_an_authorizer_of_the_document" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", components = { securitySchemes = { own = { type = "apiKey", in = "header", name = "x-token", "x-amazon-apigateway-authtype" = "custom", "x-amazon-apigateway-authorizer" = { type = "token" } } } }, paths = { "/a" = { get = { security = [{ own = [] }] } } } })
      operations  = { "GET /a" = { cache = { key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}


# An authorizer of the document is one whatever header it reads, also the one of the key of a client.
run "rejects_a_cache_behind_an_authorizer_that_reads_the_header_of_the_key" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi    = "3.0.1"
        components = { securitySchemes = { own = { type = "apiKey", in = "header", name = "x-api-key", "x-amazon-apigateway-authorizer" = { type = "token", authorizerUri = "arn:aws:apigateway:ca-central-1:lambda:path/2015-03-31/functions/arn:aws:lambda:ca-central-1:123456789012:function:own/invocations" } } } }
        paths      = { "/a" = { get = { security = [{ own = [] }] } } }
      })
      operations = { "GET /a" = { cache = { key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_cache_behind_a_type_of_authorizer_that_reads_the_header_of_the_key" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi    = "3.0.1"
        components = { securitySchemes = { own = { type = "apiKey", in = "header", name = "x-api-key", "x-amazon-apigateway-authtype" = "custom" } } }
        paths      = { "/a" = { get = { security = [{ own = [] }] } } }
      })
      operations = { "GET /a" = { cache = { key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}
run "rejects_a_cache_behind_the_extension_of_aws" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { "x-amazon-apigateway-auth" = { type = "AWS_IAM" } } } } })
      operations  = { "GET /a" = { cache = { key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_cache_by_caller_of_an_annotated_operation" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [], "x-amazon-apigateway-integration" = { type = "mock" } } } } })
      operations  = { "GET /a" = { cache = { key_parameters = [] } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_key_besides_the_annotation" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [], "x-amazon-apigateway-integration" = { type = "mock" } } } } })
      operations  = { "GET /a" = { cache = { key_parameters = ["$request.querystring.page"], shared = true } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_cache_by_operationId_next_to_a_limit_of_any" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { operationId = "listA", security = [] }, "x-amazon-apigateway-any-method" = { security = [] } } } })
      operations  = { listA = { cache = { key_parameters = [] } }, "ANY /a" = { throttling = { rate_limit = 1, burst_limit = 1 } } }
    }
  }

  expect_failures = [var.contract]
}
