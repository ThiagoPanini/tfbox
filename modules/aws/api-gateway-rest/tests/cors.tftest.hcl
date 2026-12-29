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
  }
  routes = {
    "GET /orders"   = { integration = "orders", authorization = "iam" }
    "ANY /invoices" = { integration = "orders", authorization = "iam" }
  }
}

run "answers_no_other_origin_by_default" {
  command = plan

  assert {
    condition = (
      !can(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].options) &&
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-gateway-responses"] == {}
    )
    error_message = "Without cors, there must be no preflight and no header in the errors."
  }
}

run "answers_the_preflight_of_one_origin" {
  command = plan

  variables {
    cors = {
      allow_origins      = ["https://shop.example.com"]
      allow_methods      = ["GET", "POST"]
      allow_headers      = ["authorization", "content-type"]
      max_age_in_seconds = 600
    }
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].options["x-amazon-apigateway-integration"] == {
      type                = "mock"
      contentHandling     = "CONVERT_TO_TEXT"
      passthroughBehavior = "when_no_templates"
      requestTemplates    = { "application/json" = "{\"statusCode\": 200}" }
      responses = { default = {
        statusCode      = "200"
        contentHandling = "CONVERT_TO_TEXT"
        responseParameters = {
          "method.response.header.Access-Control-Allow-Origin"  = "'https://shop.example.com'"
          "method.response.header.Access-Control-Allow-Methods" = "'GET,POST'"
          "method.response.header.Access-Control-Allow-Headers" = "'authorization,content-type'"
          "method.response.header.Access-Control-Max-Age"       = "'600'"
        }
        responseTemplates = { "application/json" = "" }
      } }
    }
    error_message = "The preflight must be a fixed text answer with what the pages may do."
  }

  assert {
    condition = (
      !can(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].options.security) &&
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/invoices"]) == ["options", "x-amazon-apigateway-any-method"]
    )
    error_message = "Every path must answer the preflight without asking for anything."
  }

  assert {
    condition = (
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-gateway-responses"]) == ["DEFAULT_4XX", "DEFAULT_5XX"] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-gateway-responses"].DEFAULT_4XX == {
        responseParameters = { "gatewayresponse.header.Access-Control-Allow-Origin" = "'https://shop.example.com'" }
        responseTemplates  = { "application/json" = "{\"message\":$context.error.messageString}" }
      }
    )
    error_message = "The errors that API Gateway answers by itself must reach the page."
  }
}

run "echoes_the_origin_of_the_page_among_several" {
  command = plan

  variables {
    cors = {
      allow_origins     = ["https://shop.example.com", "https://admin.example.com"]
      allow_credentials = true
      expose_headers    = ["x-id"]
    }
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].options["x-amazon-apigateway-integration"].responses.default.responseParameters == {
        "method.response.header.Access-Control-Allow-Origin"      = "'https://shop.example.com'"
        "method.response.header.Access-Control-Allow-Credentials" = "'true'"
        "method.response.header.Vary"                             = "'Origin'"
      } &&
      strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].options["x-amazon-apigateway-integration"].responses.default.responseTemplates["application/json"], "#if($origin == 'https://admin.example.com')#set($context.responseOverride.header.Access-Control-Allow-Origin = $origin)#{end}")
    )
    error_message = "With several origins, the answer must take the one of the page, and say that it varies."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-gateway-responses"].DEFAULT_5XX.responseParameters["gatewayresponse.header.Access-Control-Allow-Origin"] == "method.request.header.origin" &&
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-gateway-responses"].DEFAULT_5XX.responseParameters["gatewayresponse.header.Access-Control-Expose-Headers"] == "'x-id'"
    )
    error_message = "An error must also echo the origin and expose the headers."
  }
}

# The body comes right after what takes the origin of the page: a letter glued to #end would be no directive at all.
run "keeps_a_fixed_answer_apart_from_what_takes_the_origin" {
  command = plan

  variables {
    integrations = { up = { mock = { body = "up" } } }
    routes       = { "GET /health" = { integration = "up", authorization = "public" } }
    cors         = { allow_origins = ["https://shop.example.com", "https://admin.example.com"] }
  }

  assert {
    condition = (
      endswith(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/health"].get["x-amazon-apigateway-integration"].responses.default.responseTemplates["application/json"], "#{end}up") &&
      !strcontains(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/health"].get["x-amazon-apigateway-integration"].responses.default.responseTemplates["application/json"], "#end")
    )
    error_message = "Each directive that ends must be closed between braces, to take any text after it."
  }
}

run "changes_the_errors_of_api_gateway" {
  command = plan

  variables {
    gateway_responses = {
      THROTTLED     = { status_code = 503, headers = { "Retry-After" = "1" }, body = "{\"wait\":true}" }
      ACCESS_DENIED = {}
    }
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-gateway-responses"] == {
      ACCESS_DENIED = {
        responseParameters = {}
        responseTemplates  = { "application/json" = "{\"message\":$context.error.messageString}" }
      }
      THROTTLED = {
        statusCode         = "503"
        responseParameters = { "gatewayresponse.header.Retry-After" = "'1'" }
        responseTemplates  = { "application/json" = "{\"wait\":true}" }
      }
    }
    error_message = "The errors must be changed as asked."
  }
}

run "rejects_cors_without_an_origin" {
  command = plan

  variables {
    cors = { allow_origins = [] }
  }

  expect_failures = [var.cors]
}

run "rejects_credentials_from_any_origin" {
  command = plan

  variables {
    cors = { allow_origins = ["*"], allow_credentials = true }
  }

  expect_failures = [var.cors]
}

run "rejects_origins_without_a_value" {
  command = plan

  variables {
    cors = { allow_origins = null }
  }

  expect_failures = [var.cors]
}

run "lets_any_origin_in_when_the_star_is_among_others" {
  command = plan

  variables {
    cors = { allow_origins = ["https://shop.example.com", "*"] }
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].options["x-amazon-apigateway-integration"].responses.default.responseParameters == {
        "method.response.header.Access-Control-Allow-Origin" = "'*'"
      } &&
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-gateway-responses"].DEFAULT_4XX.responseParameters == {
        "gatewayresponse.header.Access-Control-Allow-Origin" = "'*'"
      }
    )
    error_message = "With \"*\" in the list, every origin must be let in, by the preflight and by the errors."
  }
}
