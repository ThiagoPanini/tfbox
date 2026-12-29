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
    status = { mock = { body = "ok" } }
  }
  authorizers = {
    login = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
  }
}

run "takes_only_the_routes_of_a_document" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi     = <<-YAML
        openapi: 3.1.0
        info: { title: Orders, version: "2.3" }
        security: [{ login: [orders/read] }]
        paths:
          /orders:
            get:
              operationId: listOrders
              responses: { "200": { description: ok } }
            post:
              security: [{ iam: [], api_key: [] }]
              responses: { "200": { description: ok } }
          /status:
            get:
              security: []
              responses: { "200": { description: ok } }
          /partners:
            get:
              security: [{ partner_key: [] }]
              responses: { "200": { description: ok } }
            post:
              security: [{ iam: [], partner_key: [] }]
              responses: { "200": { description: ok } }
        components:
          securitySchemes:
            partner_key: { type: apiKey, in: header, name: X-API-Key }
          schemas:
            Order: { type: object }
      YAML
      operations = {
        listOrders    = { throttling = { rate_limit = 5, burst_limit = 2 } }
        "GET /status" = { integration = "status" }
      }
    }
  }

  assert {
    condition = (
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths) == ["/orders", "/partners", "/status"] &&
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).components) == ["securitySchemes"] &&
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).components.securitySchemes) == ["api_key", "iam", "login"] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).openapi == "3.0.1" &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).info == { title = "shop", version = "2.3" }
    )
    error_message = "Without annotations and validation, only the routes must reach AWS, under the name of the API."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].get.security == [{ login = ["orders/read"] }] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].post.security == [{ iam = [] }, { api_key = [] }] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/status"].get.security == [] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/status"].get["x-amazon-apigateway-auth"] == { type = "NONE" }
    )
    error_message = "Each operation must ask what it says, or what the root of the document says."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/partners"].get.security == [{ api_key = [] }] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/partners"].get["x-amazon-apigateway-auth"] == { type = "NONE" } &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/partners"].post.security == [{ iam = [] }, { api_key = [] }]
    )
    error_message = "A scheme of the header x-api-key asks for the key of a client, and for no authorizer."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/status"].get["x-amazon-apigateway-integration"].type == "mock" &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].get["x-amazon-apigateway-integration"].uri, "$${stageVariables.orders}") &&
      aws_api_gateway_method_settings.route["listOrders"].method_path == "~1orders/GET" &&
      aws_api_gateway_method_settings.route["listOrders"].settings[0].throttling_rate_limit == 5
    )
    error_message = "What differs for an operation must apply to it, by operationId or by METHOD /path."
  }
}

run "imports_a_validated_document_whole" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      validation  = "body"
      openapi = jsonencode({
        openapi  = "3.0.3"
        info     = { title = "Orders", version = "1.2" }
        security = [{ iam = [] }]
        components = {
          schemas         = { Order = { type = "object", required = ["id"] } }
          securitySchemes = { unused = { type = "http", scheme = "basic" } }
        }
        "x-amazon-apigateway-request-validators" = { mine = { validateRequestBody = false, validateRequestParameters = true } }
        paths = {
          "/orders/{id}" = {
            parameters = [{ name = "id", in = "path", required = true, schema = { type = "integer" } }]
            summary    = "An order"
            put = {
              requestBody = { required = true, content = { "application/json" = { schema = { "$ref" = "#/components/schemas/Order" } } } }
              responses   = { "200" = { description = "ok" } }
            }
            get = { security = [], responses = { "200" = { description = "ok" } } }
          }
        }
      })
    }
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).openapi == "3.0.3" &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).components.schemas.Order.required == ["id"] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).components.securitySchemes.iam["x-amazon-apigateway-authtype"] == "awsSigv4" &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).components.securitySchemes.unused.scheme == "basic" &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].summary == "An order" &&
      !can(jsondecode(aws_api_gateway_rest_api_put.this.body).security)
    )
    error_message = "The whole document must reach AWS, without a security at the root, which a REST API does not read."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-request-validator"] == "body" &&
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-request-validators"]) == ["all", "body", "mine", "parameters"] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-request-validators"].body == { validateRequestBody = true, validateRequestParameters = false }
    )
    error_message = "The validators of the document must add to the ones of the module."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].put.security == [{ iam = [] }] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].get.security == [] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].get["x-amazon-apigateway-auth"] == { type = "NONE" }
    )
    error_message = "The security of the root must be copied to each operation without its own."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].put["x-amazon-apigateway-integration"].type == "aws_proxy" &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].put.requestBody.required &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].put.parameters == []
    )
    error_message = "Each operation must get what it lacks, and keep what it has, without declaring a parameter twice."
  }
}

# The integration of a service and of a fixed answer names codes and headers, which the operation has to declare.
run "adds_what_the_module_needs_to_the_answers_of_the_document" {
  command = plan

  variables {
    cors = { allow_origins = ["https://shop.example.com"] }
    integrations = {
      status = { mock = { body = "ok" } }
      jobs = {
        service = {
          subtype    = "SQS-SendMessage"
          role_arn   = "arn:aws:iam::123456789012:role/api"
          parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/jobs", MessageBody = "$request.body" }
        }
      }
    }
    contract = {
      integration = "jobs"
      validation  = "body"
      operations  = { "GET /status" = { integration = "status" } }
      openapi = jsonencode({
        openapi = "3.0.1"
        components = {
          responses = { Refused = { description = "Refused", headers = { "x-reason" = { schema = { type = "string" } } } } }
        }
        paths = {
          "/jobs" = {
            post = {
              security = []
              responses = {
                "200" = { description = "Queued", headers = { "x-mine" = { schema = { type = "integer" } } } }
                "400" = { "$ref" = "#/components/responses/Refused" }
                "404" = { description = "No queue" }
              }
            }
          }
          "/status" = { get = { security = [], responses = { "204" = { description = "Nothing" } } } }
        }
      })
    }
  }

  assert {
    condition = (
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/jobs"].post.responses) == ["200", "400", "404", "502"] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/jobs"].post.responses["200"] == {
        description = "Queued"
        headers     = { "Access-Control-Allow-Origin" = { schema = { type = "string" } }, "x-mine" = { schema = { type = "integer" } } }
      } &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/jobs"].post.responses["400"].description == "Refused" &&
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/jobs"].post.responses["400"].headers) == ["Access-Control-Allow-Origin", "x-reason"] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/jobs"].post.responses["404"] == { description = "No queue" } &&
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/status"].get.responses) == ["200", "204"] &&
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/status"].get.responses["200"].headers) == ["Access-Control-Allow-Origin"]
    )
    error_message = "The codes and headers of the module must add to the ones of the document, which win."
  }
}

# AWS is the one to say what it takes. The module only looks an operationId up when contract.operations names it.
run "takes_a_document_that_repeats_an_operationId" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi = "3.0.1"
        paths = {
          "/a" = { get = { operationId = "list", security = [] } }
          "/b" = { get = { operationId = "list", security = [] } }
        }
      })
      operations = { "GET /a" = { throttling = { rate_limit = 5, burst_limit = 2 } } }
    }
  }

  assert {
    condition     = aws_api_gateway_method_settings.route["GET /a"].method_path == "~1a/GET"
    error_message = "A repeated operationId that nothing names must not stop the plan."
  }
}

# What the call writes in gateway_responses wins over the document, field by field, and no header of cors is lost.
run "puts_the_errors_of_the_call_over_the_ones_of_the_document" {
  command = plan

  variables {
    cors = { allow_origins = ["https://shop.example.com"] }
    gateway_responses = {
      DEFAULT_4XX = { status_code = 400, headers = { "x-both" = "call" }, body = "{\"call\":true}" }
    }
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi = "3.0.1"
        paths   = { "/a" = { get = { security = [] } } }
        "x-amazon-apigateway-gateway-responses" = {
          DEFAULT_4XX = {
            statusCode         = "418"
            responseParameters = { "gatewayresponse.header.x-both" = "'document'", "gatewayresponse.header.x-document" = "'document'", "gatewayresponse.header.Access-Control-Allow-Origin" = "'*'" }
            responseTemplates  = { "application/json" = "{\"document\":true}" }
          }
          THROTTLED = { statusCode = "503", responseTemplates = { "application/json" = "{\"wait\":true}" } }
        }
      })
    }
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-gateway-responses"] == {
      DEFAULT_4XX = {
        statusCode = "400"
        responseParameters = {
          "gatewayresponse.header.Access-Control-Allow-Origin" = "'https://shop.example.com'"
          "gatewayresponse.header.x-both"                      = "'call'"
          "gatewayresponse.header.x-document"                  = "'document'"
        }
        responseTemplates = { "application/json" = "{\"call\":true}" }
      }
      DEFAULT_5XX = {
        responseParameters = { "gatewayresponse.header.Access-Control-Allow-Origin" = "'https://shop.example.com'" }
        responseTemplates  = { "application/json" = "{\"message\":$context.error.messageString}" }
      }
      THROTTLED = {
        statusCode         = "503"
        responseParameters = { "gatewayresponse.header.Access-Control-Allow-Origin" = "'https://shop.example.com'" }
        responseTemplates  = { "application/json" = "{\"wait\":true}" }
      }
    }
    error_message = "The call must win, the document must stay where the call says nothing, and every error must reach the page."
  }
}

run "rejects_a_contract_without_a_document" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = null }
  }

  expect_failures = [var.contract]
}

run "keeps_what_an_annotated_operation_says" {
  command = plan

  variables {
    contract = {
      integration      = "orders"
      fail_on_warnings = false
      openapi = jsonencode({
        openapi = "3.0.1"
        info    = { title = "Exported", version = "1" }
        servers = [{ url = "https://old.example.com" }]
        paths = {
          "/legacy" = {
            get = {
              security                          = []
              responses                         = { "200" = { description = "ok" } }
              "x-amazon-apigateway-integration" = { type = "http_proxy", httpMethod = "GET", uri = "https://example.com/legacy" }
            }
          }
          "/orders" = {
            get = { security = [{ login = [] }], responses = { "200" = { description = "ok" } } }
            "x-amazon-apigateway-any-method" = {
              security  = [{ iam = [] }]
              responses = { "200" = { description = "ok" } }
            }
          }
        }
      })
      operations = {
        "GET /legacy" = { api_key_required = true, throttling = { rate_limit = 1, burst_limit = 1 } }
        "ANY /orders" = { throttling = { rate_limit = 2, burst_limit = 2 } }
      }
    }
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/legacy"].get["x-amazon-apigateway-integration"] == {
      type       = "http_proxy"
      httpMethod = "GET"
      uri        = "https://example.com/legacy"
    }
    error_message = "An operation with its own integration must keep it."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/legacy"].get["x-amazon-apigateway-auth"] == { type = "NONE" } &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/legacy"].get.security == [{ api_key = [] }]
    )
    error_message = "A public operation must say so, also when annotated, and ask for the key when told."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).info == { title = "shop", version = "1" } &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).servers[0].url == "/" &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"]["x-amazon-apigateway-any-method"]["x-amazon-apigateway-integration"].uri, "$${stageVariables.orders}") &&
      !aws_api_gateway_rest_api_put.this.fail_on_warnings
    )
    error_message = "The module must keep the name, the addresses and the warnings as asked."
  }

  assert {
    condition = (
      aws_api_gateway_method_settings.route["POST /orders"].settings[0].throttling_rate_limit == 2 &&
      aws_api_gateway_method_settings.route["GET /orders"].settings[0].throttling_rate_limit == 1000 &&
      aws_api_gateway_method_settings.route["GET /legacy"].settings[0].throttling_rate_limit == 1
    )
    error_message = "A limit of ANY must not reach a method that the document declares."
  }
}

run "rejects_a_validated_document_of_3_1" {
  command = plan

  variables {
    contract = { integration = "orders", validation = "all", openapi = jsonencode({ openapi = "3.1.0", paths = { "/a" = { get = { security = [] } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_an_annotated_document_of_3_1" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.1.0", "x-amazon-apigateway-minimum-compression-size" = 1, paths = { "/a" = { get = { security = [] } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_an_operation_that_does_not_say_who_calls_it" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = "{\"openapi\":\"3.0.1\",\"paths\":{\"/a\":{\"get\":{}}}}" }
  }

  expect_failures = [var.contract]
}

run "rejects_an_unknown_scheme" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = "{\"openapi\":\"3.0.1\",\"paths\":{\"/a\":{\"get\":{\"security\":[{\"other\":[]}]}}}}" }
  }

  expect_failures = [var.contract]
}

run "rejects_a_scheme_of_a_key_in_another_header" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi     = "{\"openapi\":\"3.0.1\",\"components\":{\"securitySchemes\":{\"other\":{\"type\":\"apiKey\",\"in\":\"header\",\"name\":\"x-token\"}}},\"paths\":{\"/a\":{\"get\":{\"security\":[{\"other\":[]}]}}}}"
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_scheme_of_another_type_in_the_header_of_the_key" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi     = "{\"openapi\":\"3.0.1\",\"components\":{\"securitySchemes\":{\"other\":{\"type\":\"http\",\"name\":\"x-api-key\"}}},\"paths\":{\"/a\":{\"get\":{\"security\":[{\"other\":[]}]}}}}"
    }
  }

  expect_failures = [var.contract]
}

# A REST API takes one authorizer on a method: with two, the route would end up open.
run "rejects_two_authorizers_on_one_operation" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = "{\"openapi\":\"3.0.1\",\"paths\":{\"/a\":{\"get\":{\"security\":[{\"login\":[]},{\"iam\":[]}]}}}}" }
  }

  expect_failures = [var.contract]
}

# An authorizer of the document that reads its token from x-api-key is no key of a client: taken for one, its routes
# would be open.
run "keeps_the_authorizer_of_the_document_that_reads_the_header_of_the_key" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi = "3.0.1"
        components = {
          securitySchemes = {
            tenant = { type = "apiKey", in = "header", name = "x-api-key", "x-amazon-apigateway-authtype" = "custom", "x-amazon-apigateway-authorizer" = { type = "token", authorizerUri = "arn:aws:apigateway:ca-central-1:lambda:path/2015-03-31/functions/arn:aws:lambda:ca-central-1:123456789012:function:tenant/invocations" } }
          }
        }
        paths = {
          "/mine" = { get = { security = [{ tenant = [] }] } }
          "/old"  = { get = { security = [{ tenant = [] }], "x-amazon-apigateway-integration" = { type = "mock" } } }
        }
      })
    }
  }

  assert {
    condition = alltrue([
      for path in ["/mine", "/old"] :
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths[path].get.security == [{ tenant = [] }] &&
      !can(jsondecode(aws_api_gateway_rest_api_put.this.body).paths[path].get["x-amazon-apigateway-auth"])
    ])
    error_message = "A scheme with an authorizer must ask it, and never only the key of a client."
  }
}

run "rejects_a_second_authorizer_that_reads_the_header_of_the_key" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi    = "3.0.1"
        components = { securitySchemes = { tenant = { type = "apiKey", in = "header", name = "x-api-key", "x-amazon-apigateway-authorizer" = { type = "token", authorizerUri = "arn:aws:apigateway:ca-central-1:lambda:path/2015-03-31/functions/arn:aws:lambda:ca-central-1:123456789012:function:tenant/invocations" } } } }
        paths      = { "/a" = { get = { security = [{ tenant = [], login = [] }] } } }
      })
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_second_authorizer_of_a_type_that_reads_the_header_of_the_key" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi    = "3.0.1"
        components = { securitySchemes = { tenant = { type = "apiKey", in = "header", name = "x-api-key", "x-amazon-apigateway-authtype" = "custom" } } }
        paths      = { "/a" = { get = { security = [{ tenant = [], login = [] }] } } }
      })
    }
  }

  expect_failures = [var.contract]
}

run "rejects_an_authorizer_of_the_document_named_api_key" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi    = "3.0.1"
        components = { securitySchemes = { api_key = { type = "apiKey", in = "header", name = "x-api-key", "x-amazon-apigateway-authorizer" = { type = "token", authorizerUri = "arn:aws:apigateway:ca-central-1:lambda:path/2015-03-31/functions/arn:aws:lambda:ca-central-1:123456789012:function:tenant/invocations" } } } }
        paths      = { "/a" = { get = { security = [{ api_key = [] }] } } }
      })
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_type_of_authorizer_on_the_scheme_named_api_key" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi    = "3.0.1"
        components = { securitySchemes = { api_key = { type = "apiKey", in = "header", name = "x-api-key", "x-amazon-apigateway-authtype" = "custom" } } }
        paths      = { "/a" = { get = { security = [{ api_key = [] }] } } }
      })
    }
  }

  expect_failures = [var.contract]
}

run "rejects_ping_in_a_contract_at_the_root_of_a_domain" {
  command = plan

  variables {
    domain = { name = "api.example.com" }
    contract = {
      integration = "orders"
      openapi     = <<-YAML
        openapi: 3.0.1
        info: { title: Orders, version: "1" }
        paths:
          /ping:
            get:
              security: []
              responses: { "200": { description: ok } }
      YAML
    }
  }

  expect_failures = [var.contract]
}

run "rejects_sping_in_a_contract_at_the_root_of_a_domain" {
  command = plan

  variables {
    domain = { name = "api.example.com" }
    contract = {
      integration = "orders"
      openapi     = <<-YAML
        openapi: 3.0.1
        info: { title: Orders, version: "1" }
        paths:
          /sping:
            get:
              security: []
              responses: { "200": { description: ok } }
      YAML
    }
  }

  expect_failures = [var.contract]
}

run "takes_the_scopes_of_a_token_of_a_user_pool" {
  command = plan

  variables {
    authorizers = { pool = { cognito = { user_pool_arns = ["arn:aws:cognito-idp:ca-central-1:123456789012:userpool/ca-central-1_abc123"] } } }
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [{ pool = ["orders/read"] }] } } } })
    }
  }

  assert {
    condition     = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/a"].get.security == [{ pool = ["orders/read"] }]
    error_message = "The route must ask the scopes of the pool."
  }
}

run "rejects_a_document_of_openapi_2" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ swagger = "2.0", paths = { "/a" = { get = { security = [] } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_a_text_that_is_no_document" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = "not: [a, document" }
  }

  expect_failures = [var.contract]
}

run "rejects_a_validation_that_does_not_exist" {
  command = plan

  variables {
    contract = { integration = "orders", validation = "headers", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [] } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_a_document_without_operations" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { summary = "nothing" } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_a_method_that_a_rest_api_does_not_have" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [] }, trace = { security = [] } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_a_path_without_a_slash" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [] } }, "b" = { get = { security = [] } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_a_path_that_is_no_mapping" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [] } }, "/b" = "see /a" } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_an_operation_that_is_no_mapping" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", security = [], paths = { "/a" = { get = "see /b" } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_a_path_written_elsewhere" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [] } }, "/b" = { "$ref" = "#/components/pathItems/a" } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_an_operation_written_elsewhere" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", security = [], paths = { "/a" = { get = { "$ref" = "#/components/operations/a" } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_an_empty_mapping_as_security" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = {} } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_an_empty_requirement" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [{}] } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_security_as_a_text" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = "iam" } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_a_scope_that_is_no_text" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [{ login = [{ orders = "read" }] }] } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_an_empty_scope" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [{ login = [""] }] } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_scopes_of_iam" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [{ iam = ["orders/read"] }] } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_scopes_of_a_function" {
  command = plan

  variables {
    authorizers = { own = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:authorizer" } } }
    contract    = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [{ own = ["orders/read"] }] } } } }) }
  }

  expect_failures = [var.contract]
}

run "rejects_two_names_for_the_variable_of_a_point_of_the_paths" {
  command = plan

  variables {
    contract = { integration = "orders", openapi = jsonencode({ openapi = "3.0.1", paths = { "/a/{id}" = { get = { security = [] } }, "/a/{other}/b" = { get = { security = [] } } } }) }
  }

  expect_failures = [var.contract]
}

# The extension of AWS also says who calls an operation, and what is not an operation may be written anywhere.
run "takes_what_the_document_says_to_aws_alone" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi = "3.0.1"
        paths = {
          "/a" = {
            "x-owner" = { "$ref" = "#/x-owners/shop" }
            get       = { "x-amazon-apigateway-auth" = { type = "AWS_IAM" } }
          }
        }
      })
    }
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/a"].get["x-amazon-apigateway-auth"] == { type = "AWS_IAM" } &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/a"].get.security == []
    )
    error_message = "What the document says to AWS about who calls must be kept."
  }
}

run "rejects_what_differs_for_an_operation_that_is_not_there" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { summary = "a", get = { operationId = "listA", security = [] } } } })
      operations  = { listB = {} }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_what_differs_for_a_field_that_is_no_operation" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { summary = "a", get = { operationId = "listA", security = [] } } } })
      operations  = { "SUMMARY /a" = {} }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_an_operation_named_twice" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { summary = "a", get = { operationId = "listA", security = [] } } } })
      operations  = { listA = {}, "GET /a" = {} }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_an_operation_without_a_destination" {
  command = plan

  variables {
    contract = {
      openapi = jsonencode({ openapi = "3.0.1", paths = { "/a" = { summary = "a", get = { operationId = "listA", security = [] } } } })
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_destination_of_an_operation_that_integrations_does_not_have" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { summary = "a", get = { operationId = "listA", security = [] } } } })
      operations  = { listA = { integration = "nothing" } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_destination_for_an_operation_with_one_of_its_own" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { security = [], "x-amazon-apigateway-integration" = { type = "mock" } } } } })
      operations  = { "GET /a" = { integration = "status" } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_an_operation_limit_of_zero_requests_a_second" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { summary = "a", get = { operationId = "listA", security = [] } } } })
      operations  = { listA = { throttling = { rate_limit = 0, burst_limit = 1 } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_an_operation_burst_of_zero" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { summary = "a", get = { operationId = "listA", security = [] } } } })
      operations  = { listA = { throttling = { rate_limit = 1, burst_limit = 0 } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_any_with_a_limit_named_by_its_operationId" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { "x-amazon-apigateway-any-method" = { operationId = "everything", security = [] } } } })
      operations  = { everything = { throttling = { rate_limit = 1, burst_limit = 1 } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_limit_by_operationId_next_to_the_one_of_any" {
  command = plan

  variables {
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { get = { operationId = "listA", security = [] }, "x-amazon-apigateway-any-method" = { security = [] } } } })
      operations  = { listA = { throttling = { rate_limit = 1, burst_limit = 1 } }, "ANY /a" = { throttling = { rate_limit = 2, burst_limit = 2 } } }
    }
  }

  expect_failures = [var.contract]
}

run "rejects_a_claim_of_cognito_in_a_parameter_of_json" {
  command = plan

  variables {
    integrations = {
      queue = {
        service = {
          subtype  = "SQS-SendMessage"
          role_arn = "arn:aws:iam::123456789012:role/shop"
          parameters = {
            QueueUrl          = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders"
            MessageBody       = "$request.body"
            MessageGroupId    = "$context.authorizer.claims.sub"
            MessageAttributes = "$context.authorizer.claims.attributes"
          }
        }
      }
    }
    authorizers = { pool = { cognito = { user_pool_arns = ["arn:aws:cognito-idp:ca-central-1:123456789012:userpool/ca-central-1_abc123"] } } }
    contract = {
      integration = "queue"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { post = { security = [{ pool = [] }] } } } })
    }
  }

  expect_failures = [var.contract]
}

# A claim of Cognito is plain text, which a text takes as it comes.
run "takes_what_is_not_a_claim_in_a_parameter_of_json_of_cognito" {
  command = plan

  variables {
    integrations = {
      queue = {
        service = {
          subtype  = "SQS-SendMessage"
          role_arn = "arn:aws:iam::123456789012:role/shop"
          parameters = {
            QueueUrl          = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders"
            MessageBody       = "$request.body"
            MessageGroupId    = "$context.authorizer.claims.sub"
            MessageAttributes = "$request.body.attributes"
          }
        }
      }
    }
    authorizers = { pool = { cognito = { user_pool_arns = ["arn:aws:cognito-idp:ca-central-1:123456789012:userpool/ca-central-1_abc123"] } } }
    contract = {
      integration = "queue"
      openapi     = jsonencode({ openapi = "3.0.1", paths = { "/a" = { post = { security = [{ pool = [] }] } } } })
    }
  }

  assert {
    condition     = strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/a"].post["x-amazon-apigateway-integration"].requestTemplates["application/json"], "MessageAttributes")
    error_message = "The message must take the attributes of the body."
  }
}

run "takes_a_limit_of_any_and_of_a_method_each_by_its_name" {
  command = plan

  variables {
    contract = {
      openapi = jsonencode({
        openapi = "3.0.1"
        paths = {
          "/a" = {
            get                              = { operationId = "listA", security = [], "x-amazon-apigateway-integration" = { type = "mock" } }
            "x-amazon-apigateway-any-method" = { security = [], "x-amazon-apigateway-integration" = { type = "mock" } }
          }
        }
      })
      operations = {
        "GET /a" = { throttling = { rate_limit = 1, burst_limit = 1 } }
        "ANY /a" = { throttling = { rate_limit = 2, burst_limit = 2 } }
      }
    }
  }

  assert {
    condition = (
      aws_api_gateway_method_settings.route["GET /a"].settings[0].throttling_rate_limit == 1 &&
      aws_api_gateway_method_settings.route["POST /a"].settings[0].throttling_rate_limit == 2
    )
    error_message = "A method keeps its own limit next to the one of ANY."
  }
}
