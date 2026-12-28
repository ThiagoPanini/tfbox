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

  mock_resource "aws_security_group" {
    defaults = {
      id = "sg-0vpclink"
    }
  }

  mock_resource "aws_apigatewayv2_vpc_link" {
    defaults = {
      id = "vl1234"
    }
  }
}

variables {
  name     = "shop"
  vpc_link = { vpc_id = "vpc-0123456789abcdef0", subnet_ids = ["subnet-1", "subnet-2"] }
  integrations = {
    site = {
      load_balancer = {
        listener_arn   = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/shop/50dc6c495c0c9188/f2f7dc8efc522ab2"
        security_group = { id = "sg-0balancer" }
      }
    }
  }
  routes = {
    "GET /orders/{id}" = { integration = "site", authorization = "iam" }
  }
}

run "forwards_a_route_to_the_load_balancer_through_the_link" {
  command = plan

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].get["x-amazon-apigateway-integration"] == {
      type                = "http_proxy"
      httpMethod          = "GET"
      connectionType      = "VPC_LINK"
      connectionId        = "$${stageVariables.vpc_link_id}"
      integrationTarget   = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/app/shop/50dc6c495c0c9188"
      uri                 = "http://shop:443/orders/{id}"
      passthroughBehavior = "when_no_match"
      timeoutInMillis     = 29000
      requestParameters   = { "integration.request.path.id" = "method.request.path.id" }
    }
    error_message = "The request must go to the load balancer of the listener, with the path of the caller."
  }

  assert {
    condition = (
      aws_api_gateway_stage.this.variables == tomap({ vpc_link_id = "vl1234" }) &&
      output.vpc_link_id == "vl1234" &&
      output.vpc_link_security_group_id == "sg-0vpclink"
    )
    error_message = "The stage must name the link that the module creates."
  }

  assert {
    condition = (
      aws_security_group.vpc_link[0].name == "shop-vpc-link" &&
      aws_security_group.vpc_link[0].vpc_id == "vpc-0123456789abcdef0" &&
      aws_apigatewayv2_vpc_link.this[0].name == "shop" &&
      aws_apigatewayv2_vpc_link.this[0].subnet_ids == toset(["subnet-1", "subnet-2"]) &&
      aws_apigatewayv2_vpc_link.this[0].security_group_ids == toset(["sg-0vpclink"])
    )
    error_message = "The link must be in the subnets, with a security group of its own."
  }

  assert {
    condition = (
      aws_vpc_security_group_egress_rule.vpc_link["site"].security_group_id == "sg-0vpclink" &&
      aws_vpc_security_group_egress_rule.vpc_link["site"].referenced_security_group_id == "sg-0balancer" &&
      aws_vpc_security_group_egress_rule.vpc_link["site"].from_port == 443 &&
      aws_vpc_security_group_egress_rule.vpc_link["site"].to_port == 443 &&
      aws_vpc_security_group_egress_rule.vpc_link["site"].description == "To the load balancer of site" &&
      aws_vpc_security_group_ingress_rule.load_balancer["site"].security_group_id == "sg-0balancer" &&
      aws_vpc_security_group_ingress_rule.load_balancer["site"].referenced_security_group_id == "sg-0vpclink" &&
      aws_vpc_security_group_ingress_rule.load_balancer["site"].from_port == 443 &&
      aws_vpc_security_group_ingress_rule.load_balancer["site"].description == "From the VPC link of shop"
    )
    error_message = "The link must reach the load balancer on its port, and the load balancer must let it in."
  }
}

run "speaks_https_to_a_load_balancer_with_a_name_in_a_link_that_exists" {
  command = plan

  variables {
    vpc_link    = null
    vpc_link_id = "vl9999"
    integrations = {
      site = {
        load_balancer = {
          listener_arn   = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/net/shop/50dc6c495c0c9188/f2f7dc8efc522ab2"
          port           = 8443
          server_name    = "internal.example.com"
          security_group = { id = "sg-0balancer" }
        }
        timeout_in_seconds = 2.5
        response_streaming = true
        request_parameters = {
          "overwrite:path"             = "/v1/orders/$request.path.id"
          "overwrite:header.x-user"    = "$context.authorizer.claims.sub"
          "overwrite:header.x-source"  = "api"
          "overwrite:querystring.page" = "$request.querystring.p"
          "overwrite:header.x-colour"  = "$stageVariables.colour"
        }
      }
    }
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].get["x-amazon-apigateway-integration"] == {
      type                 = "http_proxy"
      httpMethod           = "GET"
      connectionType       = "VPC_LINK"
      connectionId         = "$${stageVariables.vpc_link_id}"
      integrationTarget    = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:loadbalancer/net/shop/50dc6c495c0c9188"
      uri                  = "https://internal.example.com:8443/v1/orders/{id}"
      passthroughBehavior  = "when_no_match"
      timeoutInMillis      = 2500
      responseTransferMode = "STREAM"
      requestParameters = {
        "integration.request.header.x-user"    = "context.authorizer.claims.sub"
        "integration.request.header.x-source"  = "'api'"
        "integration.request.header.x-colour"  = "stageVariables.colour"
        "integration.request.querystring.page" = "method.request.querystring.p"
        "integration.request.path.id"          = "method.request.path.id"
      }
    }
    error_message = "The request must be changed as asked, and sent to the name of the certificate."
  }

  assert {
    condition = (
      aws_api_gateway_stage.this.variables == tomap({ vpc_link_id = "vl9999" }) &&
      output.vpc_link_id == "vl9999" &&
      output.vpc_link_security_group_id == null &&
      length(aws_security_group.vpc_link) == 0 &&
      length(aws_apigatewayv2_vpc_link.this) == 0 &&
      length(aws_vpc_security_group_egress_rule.vpc_link) == 0 &&
      length(aws_vpc_security_group_ingress_rule.load_balancer) == 0
    )
    error_message = "With a link that exists, the module must create neither a link nor rules."
  }

  assert {
    condition     = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].get.parameters == [{ name = "id", in = "path", required = true, schema = { type = "string" } }, { name = "p", in = "query", required = false, schema = { type = "string" } }]
    error_message = "What a change reads from the request must be declared by the route."
  }
}

run "forwards_a_route_to_a_public_url" {
  command = plan

  variables {
    vpc_link = null
    integrations = {
      site = { http = { url = "https://example.com/items/{id}" } }
    }
    routes = {
      "GET /orders/{id}"  = { integration = "site", authorization = "public" }
      "GET /other/{name}" = { integration = "site", authorization = "public" }
    }
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].get["x-amazon-apigateway-integration"] == {
      type                = "http_proxy"
      httpMethod          = "GET"
      uri                 = "https://example.com/items/{id}"
      passthroughBehavior = "when_no_match"
      timeoutInMillis     = 29000
      requestParameters   = { "integration.request.path.id" = "method.request.path.id" }
    }
    error_message = "The parameters of the path must fill the braces of the URL."
  }

  assert {
    condition     = !can(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/other/{name}"].get["x-amazon-apigateway-integration"].requestParameters)
    error_message = "A parameter that the URL does not have must not be mapped."
  }

  assert {
    condition     = length(aws_api_gateway_stage.this.variables) == 0
    error_message = "Without a link, the stage must have no variable of it."
  }
}

run "answers_a_route_with_a_fixed_text" {
  command = plan

  variables {
    vpc_link = null
    integrations = {
      status = { mock = { status_code = 201, headers = { "Content-Type" = "text/plain", "x-version" = "7" }, body = "ok" } }
      empty  = { mock = {} }
    }
    routes = {
      "GET /status" = { integration = "status", authorization = "public" }
      "GET /empty"  = { integration = "empty", authorization = "public" }
    }
    cors = { allow_origins = ["*"] }
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/status"].get["x-amazon-apigateway-integration"] == {
      type                = "mock"
      httpMethod          = "GET"
      contentHandling     = "CONVERT_TO_TEXT"
      passthroughBehavior = "when_no_templates"
      requestTemplates    = { "application/json" = "{\"statusCode\": 201}" }
      timeoutInMillis     = 29000
      responses = { default = {
        statusCode      = "201"
        contentHandling = "CONVERT_TO_TEXT"
        responseParameters = {
          "method.response.header.Access-Control-Allow-Origin" = "'*'"
          "method.response.header.Content-Type"                = "'text/plain'"
          "method.response.header.x-version"                   = "'7'"
        }
        responseTemplates = { "text/plain" = "ok" }
      } }
    }
    error_message = "The answer must be the given one, as text, with the headers of CORS."
  }

  assert {
    condition = (
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/status"].get.responses) == ["201"] &&
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/status"].get.responses["201"].headers) == ["Access-Control-Allow-Origin", "Content-Type", "x-version"]
    )
    error_message = "The method must declare the status and the headers that it answers with."
  }

  assert {
    condition     = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/empty"].get["x-amazon-apigateway-integration"].responses.default.responseTemplates == { "application/json" = "" }
    error_message = "A fixed answer with no body must be empty."
  }
}

# A function of another account or region is left out of the apply of the examples as a security boundary: the
# test role reaches only its own.
run "streams_the_answer_of_a_function_and_leaves_one_of_another_region_to_its_owner" {
  command = plan

  variables {
    vpc_link = null
    integrations = {
      orders  = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" }, response_streaming = true, timeout_in_seconds = 20 }
      billing = { lambda = { arn = "arn:aws:lambda:us-east-1:123456789012:function:billing:live", permission = false } }
    }
    routes = {
      "GET /orders"  = { integration = "orders", authorization = "iam" }
      "GET /billing" = { integration = "billing", authorization = "iam" }
    }
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].get["x-amazon-apigateway-integration"] == {
        type                 = "aws_proxy"
        httpMethod           = "POST"
        uri                  = "arn:aws:apigateway:ca-central-1:lambda:path/2021-11-15/functions/arn:aws:lambda:ca-central-1:123456789012:function:$${stageVariables.orders}/response-streaming-invocations"
        passthroughBehavior  = "when_no_match"
        timeoutInMillis      = 20000
        responseTransferMode = "STREAM"
      }
    )
    error_message = "A streaming function must be invoked so, and answer as it goes."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/billing"].get["x-amazon-apigateway-integration"].uri == "arn:aws:apigateway:ca-central-1:lambda:path/2015-03-31/functions/arn:aws:lambda:us-east-1:123456789012:function:billing:live/invocations" &&
      keys(aws_lambda_permission.integration) == ["orders"] &&
      aws_api_gateway_stage.this.variables == tomap({ orders = "orders" })
    )
    error_message = "A function without permission of the module must be named by its ARN, and have neither permission nor variable."
  }
}

run "rejects_an_arn_that_is_not_of_a_function" {
  command = plan

  variables {
    integrations = { site = { lambda = { arn = "arn:aws:sqs:ca-central-1:123456789012:orders" } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_cloud_map" {
  command = plan

  variables {
    integrations = { site = { service_discovery = { arn = "arn:aws:servicediscovery:ca-central-1:123456789012:service/srv-1" } } }
  }

  expect_failures = [var.integrations]
}

run "rejects_two_names_that_differ_only_by_a_hyphen" {
  command = plan

  variables {
    integrations = {
      "my-site" = { http = { url = "https://example.com" } }
      my_site   = { http = { url = "https://example.com" } }
    }
    routes = { "GET /a" = { integration = "my_site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_changes_to_the_answer" {
  command = plan

  variables {
    integrations = { site = { http = { url = "https://example.com" }, response_parameters = { "404" = { "overwrite:statuscode" = "410" } } } }
    routes       = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_the_event_of_format_2" {
  command = plan

  variables {
    integrations = { site = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders", payload_format_version = "2.0" } } }
    routes       = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

# A load balancer without server_name is left out of the apply of the examples for cost: an Application Load Balancer
# that listens over HTTP is refused by check:security, so it takes a Network Load Balancer of its own, with its fixed
# charge.
run "asks_the_load_balancer_for_the_path_of_the_caller_in_one_it_writes" {
  command = plan

  variables {
    integrations = {
      root = {
        load_balancer      = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/shop/50dc6c495c0c9188/f2f7dc8efc522ab2" }
        request_parameters = { "overwrite:path" = "$request.path" }
      }
      under = {
        load_balancer      = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/shop/50dc6c495c0c9188/f2f7dc8efc522ab2" }
        request_parameters = { "overwrite:path" = "/o'neill$${request.path}" }
      }
      bare = {
        load_balancer      = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/shop/50dc6c495c0c9188/f2f7dc8efc522ab2" }
        request_parameters = { "overwrite:path" = "$request.path.proxy" }
      }
    }
    routes = {
      "GET /"                = { integration = "root", authorization = "iam" }
      "GET /orders/{id}"     = { integration = "root", authorization = "iam" }
      "ANY /files/{proxy+}"  = { integration = "under", authorization = "iam" }
      "ANY /images/{proxy+}" = { integration = "bare", authorization = "iam" }
    }
  }

  assert {
    condition = [for path in ["/", "/orders/{id}", "/files/{proxy+}", "/images/{proxy+}"] :
      one(values(jsondecode(aws_api_gateway_rest_api_put.this.body).paths[path]))["x-amazon-apigateway-integration"].uri
      ] == [
      "http://shop:443/",
      "http://shop:443/orders/{id}",
      "http://shop:443/o'neill/files/{proxy}",
      "http://shop:443/{proxy}",
    ]
    error_message = "$request.path must be the path of the route, and a path must start with a slash."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders/{id}"].get["x-amazon-apigateway-integration"].requestParameters == { "integration.request.path.id" = "method.request.path.id" } &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/files/{proxy+}"]["x-amazon-apigateway-any-method"]["x-amazon-apigateway-integration"].requestParameters == { "integration.request.path.proxy" = "method.request.path.proxy" }
    )
    error_message = "The parameters of the path of the route must fill the braces."
  }
}

# A REST API neither appends to a value nor removes one.
run "rejects_appending_to_the_request" {
  command = plan

  variables {
    integrations = { site = {
      load_balancer      = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/shop/50dc6c495c0c9188/f2f7dc8efc522ab2" }
      request_parameters = { "append:header.x-id" = "1" }
    } }
    routes = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_removing_from_the_request" {
  command = plan

  variables {
    integrations = { site = { http = { url = "https://example.com" }, request_parameters = { "remove:querystring.page" = "1" } } }
    routes       = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_the_path_of_a_public_url" {
  command = plan

  variables {
    integrations = { site = { http = { url = "https://example.com" }, request_parameters = { "overwrite:path" = "/v1" } } }
    routes       = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_changes_to_the_request_of_a_function" {
  command = plan

  variables {
    integrations = { site = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" }, request_parameters = { "overwrite:header.x-id" = "1" } } }
    routes       = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_changes_to_the_request_of_a_fixed_answer" {
  command = plan

  variables {
    integrations = { site = { mock = {}, request_parameters = { "overwrite:header.x-id" = "1" } } }
    routes       = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_changes_to_the_request_of_a_subtype" {
  command = plan

  variables {
    integrations = { site = {
      service            = { subtype = "SQS-PurgeQueue", role_arn = "arn:aws:iam::123456789012:role/shop", parameters = { QueueUrl = "https://sqs.ca-central-1.amazonaws.com/123456789012/orders" } }
      request_parameters = { "overwrite:header.x-id" = "1" }
    } }
    routes = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

# Only the path joins a text and a value of the request.
run "rejects_a_value_made_of_a_text_and_of_the_request" {
  command = plan

  variables {
    integrations = { site = { http = { url = "https://example.com" }, request_parameters = { "overwrite:header.x-id" = "id-$${request.header.x-id}" } } }
    routes       = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_value_of_the_request_written_wrong" {
  command = plan

  variables {
    integrations = { site = { http = { url = "https://example.com" }, request_parameters = { "overwrite:header.x-id" = "$request.headers.x-id" } } }
    routes       = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_value_of_the_request_in_the_middle_of_a_text" {
  command = plan

  variables {
    integrations = { site = { http = { url = "https://example.com" }, request_parameters = { "overwrite:header.x-id" = "id $context.requestId" } } }
    routes       = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_value_without_a_value" {
  command = plan

  variables {
    integrations = { site = { http = { url = "https://example.com" }, request_parameters = { "overwrite:header.x-id" = null } } }
    routes       = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_constant_with_a_single_quote" {
  command = plan

  variables {
    integrations = { site = { http = { url = "https://example.com" }, request_parameters = { "overwrite:header.x-shop" = "it's" } } }
    routes       = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_path_with_what_is_not_of_the_path_of_the_caller" {
  command = plan

  variables {
    integrations = { site = {
      load_balancer      = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/shop/50dc6c495c0c9188/f2f7dc8efc522ab2" }
      request_parameters = { "overwrite:path" = "/v1/$context.requestId" }
    } }
    routes = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_a_path_without_a_value" {
  command = plan

  variables {
    integrations = { site = {
      load_balancer      = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/shop/50dc6c495c0c9188/f2f7dc8efc522ab2" }
      request_parameters = { "overwrite:path" = null }
    } }
    routes = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "rejects_the_host_header_of_a_load_balancer_with_a_name" {
  command = plan

  variables {
    integrations = { site = {
      load_balancer      = { listener_arn = "arn:aws:elasticloadbalancing:ca-central-1:123456789012:listener/app/shop/50dc6c495c0c9188/f2f7dc8efc522ab2", server_name = "shop.example.com" }
      request_parameters = { "overwrite:header.Host" = "other.example.com" }
    } }
    routes = { "GET /a" = { integration = "site", authorization = "public" } }
  }

  expect_failures = [var.integrations]
}

run "takes_every_form_of_a_value_of_the_request" {
  command = plan

  variables {
    integrations = {
      site = {
        http = { url = "https://example.com" }
        request_parameters = {
          "overwrite:header.x-body"       = "$request.body"
          "overwrite:header.x-field"      = "$request.body.order.id"
          "overwrite:header.x-path"       = "$request.path.id"
          "overwrite:header.x-user"       = "$context.authorizer.claims.cognito:username"
          "overwrite:header.x-price"      = "$5"
          "overwrite:querystring.$filter" = "$request.querystring.$filter"
        }
      }
    }
    routes = { "GET /a/{id}" = { integration = "site", authorization = "public" } }
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/a/{id}"].get["x-amazon-apigateway-integration"].requestParameters == {
      "integration.request.header.x-body"       = "method.request.body"
      "integration.request.header.x-field"      = "method.request.body.order.id"
      "integration.request.header.x-path"       = "method.request.path.id"
      "integration.request.header.x-user"       = "context.authorizer.claims.cognito:username"
      "integration.request.header.x-price"      = "'$5'"
      "integration.request.querystring.$filter" = "method.request.querystring.$filter"
    }
    error_message = "Each value must be written as the REST API takes it."
  }
}
