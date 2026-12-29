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
    orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
    files  = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:files:live" } }
  }
  routes = {
    "GET /orders"      = { integration = "orders", authorization = "public" }
    "ANY /orders/{id}" = { integration = "orders", authorization = "iam" }
    "POST /{path+}"    = { integration = "files", authorization = "iam" }
  }
}

run "gives_every_route_its_path_and_method" {
  command = plan

  assert {
    condition = (
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths) == ["/orders", "/orders/{id}", "/{path+}"] &&
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"]) == ["x-amazon-apigateway-any-method"] &&
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/{path+}"]) == ["post"]
    )
    error_message = "Each route must be a method of its path, with ANY written as API Gateway does."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"]["x-amazon-apigateway-any-method"].parameters == [{ name = "id", in = "path", required = true, schema = { type = "string" } }] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/{path+}"].post.parameters[0].name == "path"
    )
    error_message = "A route must declare the parameters of its path."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].get.security == [] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].get["x-amazon-apigateway-auth"] == { type = "NONE" }
    )
    error_message = "A public route must say that it asks for nothing."
  }

  assert {
    condition = (
      aws_lambda_permission.integration["files"].qualifier == "live" &&
      aws_lambda_permission.integration["files"].function_name == "arn:aws:lambda:ca-central-1:123456789012:function:files" &&
      aws_api_gateway_stage.this.variables["files"] == "files:live"
    )
    error_message = "The alias of a function must be in the permission and in the stage variable."
  }

  assert {
    condition     = length(aws_api_gateway_method_settings.route) == 0
    error_message = "A route without a limit or a cache of its own takes the ones of the stage."
  }
}

run "turns_default_into_any_on_every_node" {
  command = plan

  variables {
    routes = {
      "$default"         = { integration = "files", authorization = "iam" }
      "GET /orders/{id}" = { integration = "orders", authorization = "public" }
      "GET /status"      = { integration = "orders", authorization = "public" }
    }
  }

  assert {
    condition = keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths) == [
      "/",
      "/orders",
      "/orders/{id}",
      "/orders/{id}/{proxy+}",
      "/status",
      "/status/{proxy+}",
      "/{proxy+}",
    ]
    error_message = "$default must take every node, and what is below the ones without a variable child."
  }

  assert {
    condition = (
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"]) == ["get", "x-amazon-apigateway-any-method"] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"]["x-amazon-apigateway-any-method"].security == [{ iam = [] }] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].get.security == []
    )
    error_message = "A declared method must keep its own settings next to the ones of $default."
  }

  assert {
    condition     = strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/{proxy+}"]["x-amazon-apigateway-any-method"]["x-amazon-apigateway-integration"].uri, "$${stageVariables.files}")
    error_message = "What no route takes must go to the integration of $default."
  }
}

run "takes_what_is_below_a_greedy_path_with_default" {
  command = plan

  variables {
    routes = {
      "$default"           = { integration = "files", authorization = "iam" }
      "ANY /files/{path+}" = { integration = "files", authorization = "public" }
    }
  }

  assert {
    condition = (
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths) == ["/", "/files", "/files/{path+}", "/{proxy+}"] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/files/{path+}"]["x-amazon-apigateway-any-method"].security == []
    )
    error_message = "A greedy path already takes what is below it, and its ANY stays its own."
  }
}

run "limits_a_route_apart_from_the_stage" {
  command = plan

  variables {
    routes = {
      "GET /orders"        = { integration = "orders", authorization = "public", throttling = { rate_limit = 10, burst_limit = 5 } }
      "GET /"              = { integration = "orders", authorization = "public", throttling = { rate_limit = 1, burst_limit = 2 } }
      "ANY /files/{path+}" = { integration = "files", authorization = "iam", throttling = { rate_limit = 3, burst_limit = 4 } }
    }
    execution_logs   = { level = "INFO" }
    detailed_metrics = true
  }

  assert {
    condition = (
      aws_api_gateway_method_settings.route["GET /orders"].method_path == "~1orders/GET" &&
      aws_api_gateway_method_settings.route["GET /orders"].settings[0].throttling_rate_limit == 10 &&
      aws_api_gateway_method_settings.route["GET /orders"].settings[0].throttling_burst_limit == 5 &&
      aws_api_gateway_method_settings.route["GET /"].method_path == "~1/GET"
    )
    error_message = "A route with a limit must have it in the settings of its method."
  }

  assert {
    condition = (
      aws_api_gateway_method_settings.route["GET /orders"].settings[0].logging_level == "INFO" &&
      aws_api_gateway_method_settings.route["GET /orders"].settings[0].metrics_enabled &&
      aws_api_gateway_method_settings.route["GET /orders"].settings[0].data_trace_enabled == false &&
      aws_api_gateway_method_settings.route["GET /orders"].settings[0].caching_enabled == false
    )
    error_message = "The settings of a method replace the ones of the stage, and must repeat them."
  }

  assert {
    condition = (
      length(aws_api_gateway_method_settings.route) == 9 &&
      aws_api_gateway_method_settings.route["DELETE /files/{path+}"].method_path == "~1files~1{path+}/DELETE" &&
      aws_api_gateway_method_settings.route["PATCH /files/{path+}"].settings[0].throttling_rate_limit == 3
    )
    error_message = "AWS takes no ANY in the settings: its limit must be on each method."
  }
}

run "keeps_the_defaults_on_a_declared_method_next_to_a_limited_any" {
  command = plan

  variables {
    routes = {
      "ANY /orders" = { integration = "orders", authorization = "iam", throttling = { rate_limit = 1, burst_limit = 2 } }
      "GET /orders" = { integration = "orders", authorization = "public" }
    }
  }

  assert {
    condition = (
      aws_api_gateway_method_settings.route["POST /orders"].settings[0].throttling_rate_limit == 1 &&
      aws_api_gateway_method_settings.route["GET /orders"].settings[0].throttling_rate_limit == 1000 &&
      aws_api_gateway_method_settings.route["GET /orders"].settings[0].throttling_burst_limit == 500
    )
    error_message = "A declared method is its own route, and takes nothing from ANY of the same path."
  }
}

# The cache is left out of the apply of the examples for time: each change of it takes AWS 4 to 10 minutes.
run "keeps_the_answers_of_a_route_in_the_cache" {
  command = plan

  variables {
    cache = {}
    routes = {
      "GET /orders/{id}" = {
        integration   = "orders"
        authorization = "public"
        cache         = { key_parameters = ["$request.querystring.page", "$request.header.Accept"] }
      }
      "GET /catalog" = {
        integration   = "orders"
        authorization = "iam"
        cache         = { ttl_in_seconds = 60, key_parameters = [], shared = true }
      }
    }
  }

  assert {
    condition = (
      aws_api_gateway_stage.this.cache_cluster_enabled &&
      aws_api_gateway_stage.this.cache_cluster_size == "0.5" &&
      aws_api_gateway_method_settings.default.settings[0].caching_enabled == false
    )
    error_message = "The stage must have the cache, which only the routes that ask use."
  }

  assert {
    condition = (
      aws_api_gateway_method_settings.route["GET /orders/{id}"].settings[0].caching_enabled &&
      aws_api_gateway_method_settings.route["GET /orders/{id}"].settings[0].cache_ttl_in_seconds == 300 &&
      aws_api_gateway_method_settings.route["GET /orders/{id}"].settings[0].cache_data_encrypted &&
      aws_api_gateway_method_settings.route["GET /orders/{id}"].settings[0].require_authorization_for_cache_control &&
      aws_api_gateway_method_settings.route["GET /orders/{id}"].settings[0].throttling_rate_limit == 1000 &&
      aws_api_gateway_method_settings.route["GET /catalog"].settings[0].cache_ttl_in_seconds == 60
    )
    error_message = "A route with a cache must keep its answers, encrypted, and keep the limit of the stage."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].get["x-amazon-apigateway-integration"].cacheKeyParameters == [
        "method.request.path.id",
        "method.request.querystring.page",
        "method.request.header.Accept",
      ] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].get.parameters == [
        { name = "id", in = "path", required = true, schema = { type = "string" } },
        { name = "page", in = "query", required = false, schema = { type = "string" } },
        { name = "Accept", in = "header", required = false, schema = { type = "string" } },
      ]
    )
    error_message = "The answers must be kept by the path and by what the route says, which it must declare."
  }

  assert {
    condition     = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/catalog"].get["x-amazon-apigateway-integration"].cacheKeyParameters == []
    error_message = "A shared cache must not keep the answers by who asks."
  }
}

run "rejects_a_limit_on_default" {
  command = plan

  variables {
    routes = { "$default" = { integration = "orders", authorization = "iam", throttling = { rate_limit = 1, burst_limit = 1 } } }
  }

  expect_failures = [var.routes]
}

run "rejects_a_cache_on_default" {
  command = plan

  variables {
    cache  = {}
    routes = { "$default" = { integration = "orders", authorization = "public", cache = { key_parameters = [] } } }
  }

  expect_failures = [var.routes]
}

run "rejects_a_cache_by_caller_on_a_route_of_iam" {
  command = plan

  variables {
    cache  = {}
    routes = { "GET /orders" = { integration = "orders", authorization = "iam", cache = { key_parameters = [] } } }
  }

  expect_failures = [var.routes]
}

run "rejects_neither_routes_nor_a_contract" {
  command = plan

  variables {
    routes = {}
  }

  expect_failures = [var.routes]
}

run "rejects_routes_besides_a_contract" {
  command = plan

  variables {
    routes   = { "GET /orders" = { integration = "orders", authorization = "public" } }
    contract = { openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [] } } } }), integration = "orders" }
  }

  expect_failures = [var.routes]
}

run "rejects_a_route_without_a_method" {
  command = plan

  variables {
    routes = { "/orders" = { integration = "orders", authorization = "public" } }
  }

  expect_failures = [var.routes]
}

run "rejects_a_method_in_lowercase" {
  command = plan

  variables {
    routes = { "get /orders" = { integration = "orders", authorization = "public" } }
  }

  expect_failures = [var.routes]
}

run "rejects_a_destination_that_integrations_does_not_have" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "billing", authorization = "public" } }
  }

  expect_failures = [var.routes]
}

run "rejects_an_authorization_that_is_no_authorizer" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "orders", authorization = "login" } }
  }

  expect_failures = [var.routes]
}

run "rejects_scopes_on_a_route_of_iam" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "orders", authorization = "iam", scopes = ["orders/read"] } }
  }

  expect_failures = [var.routes]
}

run "rejects_scopes_on_a_route_of_a_function" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "orders", authorization = "company", scopes = ["orders/read"] } }
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      members = { cognito = { user_pool_arns = ["arn:aws:cognito-idp:ca-central-1:123456789012:userpool/ca-central-1_abc"] } }
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:company" } }
    }
  }

  expect_failures = [var.routes]
}

run "rejects_a_route_limit_of_zero_requests_a_second" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "orders", authorization = "public", throttling = { rate_limit = 0, burst_limit = 1 } } }
  }

  expect_failures = [var.routes]
}

run "rejects_a_route_burst_of_zero" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "orders", authorization = "public", throttling = { rate_limit = 1, burst_limit = 0 } } }
  }

  expect_failures = [var.routes]
}

# A REST API takes one variable below each path.
run "rejects_two_names_for_the_variable_of_a_point_of_the_path" {
  command = plan

  variables {
    routes = {
      "GET /orders/{id}"          = { integration = "orders", authorization = "public" }
      "GET /orders/{order}/items" = { integration = "orders", authorization = "public" }
    }
  }

  expect_failures = [var.routes]
}

run "rejects_a_greedy_variable_next_to_another" {
  command = plan

  variables {
    routes = {
      "GET /files/{id}"    = { integration = "orders", authorization = "public" }
      "ANY /files/{path+}" = { integration = "orders", authorization = "public" }
    }
  }

  expect_failures = [var.routes]
}

# AWS answers /ping and /sping itself on a domain.
run "rejects_ping_at_the_root_of_a_domain" {
  command = plan

  variables {
    routes = { "GET /ping" = { integration = "orders", authorization = "public" } }
    domain = { name = "api.example.com" }
  }

  expect_failures = [var.routes]
}

run "rejects_sping_at_the_root_of_a_domain" {
  command = plan

  variables {
    routes = { "ANY /sping" = { integration = "orders", authorization = "public" } }
    domain = { name = "api.example.com" }
  }

  expect_failures = [var.routes]
}

run "takes_the_scopes_of_a_token_of_jwt_and_of_cognito" {
  command = plan

  variables {
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      members = { cognito = { user_pool_arns = ["arn:aws:cognito-idp:ca-central-1:123456789012:userpool/ca-central-1_abc"] } }
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:company" } }
    }
    routes = {
      "GET /orders"  = { integration = "orders", authorization = "login", scopes = ["orders/read"] }
      "GET /members" = { integration = "orders", authorization = "members", scopes = ["orders/read"] }
    }
  }
}

run "takes_one_variable_below_each_path" {
  command = plan

  variables {
    routes = {
      "GET /orders/{id}"       = { integration = "orders", authorization = "public" }
      "GET /orders/{id}/items" = { integration = "orders", authorization = "public" }
      "GET /users/{user}"      = { integration = "orders", authorization = "public" }
    }
  }
}

run "takes_ping_below_a_path_of_a_domain_and_at_the_address_of_aws" {
  command = plan

  variables {
    domain = { name = "api.example.com", path = "shop" }
    routes = { "GET /ping" = { integration = "orders", authorization = "public" } }
  }
}

run "takes_ping_without_a_domain" {
  command = plan

  variables {
    routes = { "GET /ping" = { integration = "orders", authorization = "public" } }
  }
}
