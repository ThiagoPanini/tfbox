mock_provider "aws" {}

variables {
  name = "shop"
  integrations = {
    orders  = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
    reports = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:reports" } }
  }
  contract = {
    openapi     = <<-EOT
      openapi: 3.1.0
      info:
        title: Orders
        version: 1.0.0
      security:
        - iam: []
      paths:
        /orders:
          get:
            operationId: listOrders
          post: {}
        /orders/{id}:
          delete: {}
    EOT
    integration = "orders"
  }
}

run "makes_a_route_of_each_operation" {
  command = plan

  assert {
    condition     = toset(keys(aws_apigatewayv2_route.this)) == toset(["DELETE /orders/{id}", "GET /orders", "POST /orders"])
    error_message = "Each operation of the contract must be a route."
  }

  assert {
    condition     = alltrue([for route in aws_apigatewayv2_route.this : route.authorization_type == "AWS_IAM"])
    error_message = "An operation without security of its own must take the one at the root of the document."
  }

  assert {
    condition     = alltrue([for integration in aws_apigatewayv2_integration.this : integration.integration_uri == "arn:aws:lambda:ca-central-1:123456789012:function:orders"])
    error_message = "Every operation must go to the destination of the contract."
  }
}

run "asks_of_each_route_what_its_operation_declares" {
  command = plan

  variables {
    authorizers = {
      login = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
    }
    contract = {
      openapi     = <<-EOT
        openapi: 3.0.3
        security:
          - iam: []
        paths:
          /health:
            get:
              security: []
          /orders:
            get:
              security:
                - login:
                    - orders/read
            post:
              security:
                - login: []
          /orders/{id}:
            delete: {}
      EOT
      integration = "orders"
    }
  }

  override_resource {
    target          = aws_apigatewayv2_authorizer.this
    override_during = plan
    values          = { id = "au1" }
  }

  assert {
    condition = { for key, route in aws_apigatewayv2_route.this : key => route.authorization_type } == {
      "DELETE /orders/{id}" = "AWS_IAM"
      "GET /health"         = "NONE"
      "GET /orders"         = "JWT"
      "POST /orders"        = "JWT"
    }
    error_message = "Each route must ask what its operation declares, and [] opens it."
  }

  assert {
    condition     = aws_apigatewayv2_route.this["GET /orders"].authorizer_id == "au1"
    error_message = "A scheme must be the authorizer of the same name."
  }

  assert {
    condition = (
      aws_apigatewayv2_route.this["GET /orders"].authorization_scopes == toset(["orders/read"]) &&
      length(aws_apigatewayv2_route.this["POST /orders"].authorization_scopes) == 0
    )
    error_message = "The scopes of the security of an operation must go to its route."
  }
}

# One operation is named by its operationId, and the other one by its method and path.
run "gives_an_operation_its_own_destination_and_limit" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        openapi: 3.1.0
        security:
          - iam: []
        paths:
          /orders:
            get:
              operationId: listOrders
            post:
              operationId: createOrder
          /reports:
            get: {}
      EOT
      integration = "orders"
      operations = {
        createOrder    = { throttling = { rate_limit = 10, burst_limit = 20 } }
        "GET /reports" = { integration = "reports" }
      }
    }
  }

  assert {
    condition = { for key, integration in aws_apigatewayv2_integration.this : key => integration.integration_uri } == {
      "GET /orders"  = "arn:aws:lambda:ca-central-1:123456789012:function:orders"
      "GET /reports" = "arn:aws:lambda:ca-central-1:123456789012:function:reports"
      "POST /orders" = "arn:aws:lambda:ca-central-1:123456789012:function:orders"
    }
    error_message = "An operation with a destination of its own must go there, and the others to the one of the contract."
  }

  assert {
    condition = (
      length(aws_apigatewayv2_stage.this.route_settings) == 1 &&
      one(aws_apigatewayv2_stage.this.route_settings).route_key == "POST /orders" &&
      one(aws_apigatewayv2_stage.this.route_settings).throttling_rate_limit == 10 &&
      one(aws_apigatewayv2_stage.this.route_settings).throttling_burst_limit == 20
    )
    error_message = "An operation with a limit of its own must take it to its route."
  }
}

# As PHP writes it, with "\/", which a YAML reader refuses.
run "reads_a_document_in_json" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        {
          "openapi": "3.0.3",
          "paths": {
            "\/orders": { "get": { "security": [{ "iam": [] }], "responses": { "200": { "description": "ok" } } } }
          }
        }
      EOT
      integration = "orders"
    }
  }

  assert {
    condition     = tolist(keys(aws_apigatewayv2_route.this)) == tolist(["GET /orders"])
    error_message = "A contract in JSON must give its routes."
  }
}

run "refuses_a_text_that_is_no_document" {
  command = plan

  variables {
    contract = {
      openapi     = "openapi: [3.1.0"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_document_of_swagger_2" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        swagger: "2.0"
        security: [{ iam: [] }]
        paths:
          /orders:
            get: {}
      EOT
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_contract_without_operations" {
  command = plan

  variables {
    contract = {
      openapi     = "{ openapi: 3.1.0, paths: {} }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

# Its operations would give no route.
run "refuses_a_path_without_a_slash" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        openapi: 3.1.0
        security: [{ iam: [] }]
        paths:
          /orders:
            get: {}
          reports:
            get: {}
      EOT
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_path_with_a_space" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        openapi: 3.1.0
        security: [{ iam: [] }]
        paths:
          "/all orders":
            get: {}
      EOT
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_method_that_api_gateway_does_not_take" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        openapi: 3.1.0
        security: [{ iam: [] }]
        paths:
          /orders:
            get: {}
            trace: {}
      EOT
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_method_in_capitals" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        openapi: 3.1.0
        security: [{ iam: [] }]
        paths:
          /orders:
            get: {}
            POST: {}
      EOT
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

# The operations of the other file would vanish.
run "refuses_a_reference_in_place_of_a_path" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        openapi: 3.1.0
        security: [{ iam: [] }]
        paths:
          /orders:
            get: {}
          /reports:
            $ref: ./reports.yaml
      EOT
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

# The security that the other file declares would be lost.
run "refuses_a_reference_in_place_of_an_operation" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        openapi: 3.1.0
        security: [{ iam: [] }]
        paths:
          /orders:
            get:
              $ref: ./orders.yaml
      EOT
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_an_integration_annotated_for_aws" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        openapi: 3.0.3
        security: [{ iam: [] }]
        paths:
          /orders:
            get:
              x-amazon-apigateway-integration:
                type: aws_proxy
      EOT
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_any_other_annotation_of_aws" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        openapi: 3.0.3
        x-amazon-apigateway-cors: { allowOrigins: ["*"] }
        security: [{ iam: [] }]
        paths:
          /orders:
            get: {}
      EOT
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

# Only a key is an annotation, and a description may talk about one.
run "takes_a_document_that_only_mentions_an_annotation" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        openapi: 3.1.0
        x-team: orders
        security: [{ iam: [] }]
        paths:
          x-owner: orders
          /orders:
            summary: Orders
            description: 'Has no "x-amazon-apigateway-integration": the module creates it.'
            parameters: []
            servers: []
            x-note: {}
            get: {}
      EOT
      integration = "orders"
    }
  }

  assert {
    condition     = tolist(keys(aws_apigatewayv2_route.this)) == tolist(["GET /orders"])
    error_message = "What a path item has besides operations is not a route."
  }
}

run "takes_a_reference_outside_the_operations" {
  command = plan

  variables {
    contract = {
      openapi     = <<-EOT
        openapi: 3.1.0
        security: [{ iam: [] }]
        paths:
          /orders:
            x-owner: { $ref: ./owners.yaml }
            get: {}
      EOT
      integration = "orders"
    }
  }

  assert {
    condition     = length(aws_apigatewayv2_route.this) == 1
    error_message = "Only the paths and the operations have to be in the document itself."
  }
}

run "refuses_an_operation_id_that_the_contract_does_not_have" {
  command = plan

  variables {
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { operationId: listOrders } } } }"
      integration = "orders"
      operations  = { createOrder = {} }
    }
  }

  expect_failures = [var.contract]
}

run "refuses_the_name_of_what_is_not_an_operation" {
  command = plan

  variables {
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { summary: Orders, get: { operationId: listOrders } } } }"
      integration = "orders"
      operations  = { "SUMMARY /orders" = {} }
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_method_and_path_that_the_contract_does_not_have" {
  command = plan

  variables {
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { operationId: listOrders } } } }"
      integration = "orders"
      operations  = { "POST /orders" = {} }
    }
  }

  expect_failures = [var.contract]
}

# Only one of the two would apply, without a word about the other.
run "refuses_an_operation_named_twice" {
  command = plan

  variables {
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { operationId: listOrders } } } }"
      integration = "orders"
      operations  = { listOrders = {}, "GET /orders" = { integration = "reports" } }
    }
  }

  expect_failures = [var.contract]
}

run "refuses_an_operation_without_a_destination" {
  command = plan

  variables {
    contract = {
      openapi = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { operationId: listOrders } } } }"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_destination_that_is_not_an_integration" {
  command = plan

  variables {
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { operationId: listOrders } } } }"
      integration = "nope"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_destination_of_an_operation_that_is_not_an_integration" {
  command = plan

  variables {
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { operationId: listOrders } } } }"
      integration = "orders"
      operations  = { listOrders = { integration = "nope" } }
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_limit_of_an_operation_of_zero" {
  command = plan

  variables {
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { operationId: listOrders } } } }"
      integration = "orders"
      operations  = { listOrders = { throttling = { rate_limit = 0, burst_limit = 10 } } }
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_burst_of_an_operation_of_zero" {
  command = plan

  variables {
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { operationId: listOrders } } } }"
      integration = "orders"
      operations  = { listOrders = { throttling = { rate_limit = 10, burst_limit = 0 } } }
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_contract_besides_routes" {
  command = plan

  variables {
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { operationId: listOrders } } } }"
      integration = "orders"
    }
    routes = { "GET /health" = { integration = "orders", authorization = "public" } }
  }

  expect_failures = [var.routes]
}

run "refuses_neither_routes_nor_a_contract" {
  command = plan

  variables {
    contract = null
  }

  expect_failures = [var.routes]
}

# A route nobody declared would be open to anyone, or closed to everyone.
run "refuses_an_operation_without_security" {
  command = plan

  variables {
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    contract = {
      openapi     = "{ openapi: 3.1.0, paths: { /orders: { get: {} } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_an_operation_whose_security_is_left_empty" {
  command = plan

  variables {
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { security:  } } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

# API Gateway asks one authorizer of a route, and not either of two.
run "refuses_two_schemes_to_choose_from" {
  command = plan

  variables {
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }, { login: [] }], paths: { /orders: { get: {} } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_two_schemes_at_once" {
  command = plan

  variables {
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { security: [{ iam: [], login: [] }] } } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

# In OpenAPI, {} is a request with no credentials. A public route says [] instead.
run "refuses_security_that_may_be_left_out" {
  command = plan

  variables {
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{}], paths: { /orders: { get: {} } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_security_that_is_not_a_list" {
  command = plan

  variables {
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: { iam: [] }, paths: { /orders: { get: {} } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_scheme_that_is_no_authorizer" {
  command = plan

  variables {
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ basic: [] }], paths: { /orders: { get: {} } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

# It would open the route, which only [] does.
run "refuses_a_scheme_called_public" {
  command = plan

  variables {
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { security: [{ public: [] }] } } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_scopes_with_iam" {
  command = plan

  variables {
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [orders/read] }], paths: { /orders: { get: {} } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_scopes_with_a_function_authorizer" {
  command = plan

  variables {
    authorizers = {
      login   = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
      company = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } }
    }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: { security: [{ company: [orders/read] }] } } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_an_empty_destination_of_an_operation" {
  command = plan

  variables {
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: {} } } }"
      integration = "orders"
      operations  = { "GET /orders" = { integration = "" } }
    }
  }

  expect_failures = [var.contract]
}

# With a space after the colon, the route would ask for no scope at all.
run "refuses_a_scope_that_is_read_as_a_mapping" {
  command = plan

  variables {
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } } }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ login: [orders: read] }], paths: { /orders: { get: {} } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_an_empty_scope" {
  command = plan

  variables {
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } } }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ login: [''] }], paths: { /orders: { get: {} } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

run "refuses_a_scheme_without_its_list" {
  command = plan

  variables {
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } } }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ login: }], paths: { /orders: { get: {} } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

# It would give no route, without a word.
run "refuses_a_path_that_is_not_a_mapping" {
  command = plan

  variables {
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } } }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: {} }, /reports: [{ get: {} }] } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

# The security that it declares would be ignored.
run "refuses_an_operation_that_is_not_a_mapping" {
  command = plan

  variables {
    authorizers = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } } }
    contract = {
      openapi     = "{ openapi: 3.1.0, security: [{ iam: [] }], paths: { /orders: { get: {} }, /reports: { get: [{ security: [{ login: [] }] }] } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}

# Only an empty list opens a route.
run "refuses_security_that_is_an_empty_mapping" {
  command = plan

  variables {
    contract = {
      openapi     = "{ openapi: 3.1.0, security: {}, paths: { /orders: { get: {} } } }"
      integration = "orders"
    }
  }

  expect_failures = [var.contract]
}
