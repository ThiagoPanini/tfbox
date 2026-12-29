mock_provider "aws" {
  override_during = plan

  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      id            = "a1b2c3d4e5"
      region        = "ca-central-1"
      arn           = "arn:aws:apigateway:ca-central-1::/restapis/a1b2c3d4e5"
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
    "GET /orders" = { integration = "orders", authorization = "iam" }
  }
}

run "creates_a_rest_api_with_exactly_the_given_name" {
  command = plan

  assert {
    condition     = aws_api_gateway_rest_api.this.name == "shop"
    error_message = "The API must have exactly the given name."
  }

  assert {
    condition = (
      aws_api_gateway_rest_api.this.endpoint_configuration[0].types == tolist(["REGIONAL"]) &&
      aws_api_gateway_rest_api.this.endpoint_configuration[0].ip_address_type == "ipv4" &&
      aws_api_gateway_rest_api.this.disable_execute_api_endpoint == false
    )
    error_message = "By default the API must be regional, take IPv4 and keep the address of AWS."
  }

  assert {
    condition = (
      aws_api_gateway_rest_api.this.security_policy == "SecurityPolicy_TLS13_1_2_PFS_PQ_2025_09" &&
      aws_api_gateway_rest_api.this.endpoint_access_mode == "BASIC"
    )
    error_message = "The API must take TLS 1.2 and 1.3 only."
  }

  assert {
    condition     = length(coalesce(aws_api_gateway_rest_api.this.tags, {})) == 0
    error_message = "The API must have no tags by default."
  }
}

run "imports_the_routes_as_one_document" {
  command = plan

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).openapi == "3.0.1" &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).info == { title = "shop", version = "1.0" } &&
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths) == ["/orders"] &&
      keys(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"]) == ["get"]
    )
    error_message = "The document must have the name of the API and only the declared routes."
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].get["x-amazon-apigateway-integration"] == {
      type                = "aws_proxy"
      httpMethod          = "POST"
      uri                 = "arn:aws:apigateway:ca-central-1:lambda:path/2015-03-31/functions/arn:aws:lambda:ca-central-1:123456789012:function:$${stageVariables.orders}/invocations"
      passthroughBehavior = "when_no_match"
      timeoutInMillis     = 29000
    }
    error_message = "A route of a function must be a proxy to it, named by a stage variable, that waits 29 seconds."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].get.security == [{ iam = [] }] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).components.securitySchemes.iam["x-amazon-apigateway-authtype"] == "awsSigv4" &&
      !can(jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].get["x-amazon-apigateway-auth"])
    )
    error_message = "A route of iam must ask for a signed request."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-security-policy"] == "SecurityPolicy_TLS13_1_2_PFS_PQ_2025_09" &&
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-endpoint-access-mode"] == "BASIC" &&
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-api-key-source"] == "HEADER" &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).servers[0]["x-amazon-apigateway-endpoint-configuration"] == { disableExecuteApiEndpoint = false }
    )
    error_message = "The document must carry what an import would otherwise put back to the default of AWS."
  }

  assert {
    condition     = !can(jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-policy"])
    error_message = "A public API must have no policy by default."
  }

  assert {
    condition     = aws_api_gateway_rest_api_put.this.fail_on_warnings
    error_message = "A warning of the import must stop the apply."
  }

  assert {
    condition     = aws_api_gateway_deployment.this.triggers == tomap({ document = sha1(aws_api_gateway_rest_api_put.this.body) })
    error_message = "A change of the document must publish the API again."
  }
}

run "serves_the_api_at_a_stage_with_limits_and_logs" {
  command = plan

  assert {
    condition = (
      aws_api_gateway_stage.this.stage_name == "live" &&
      aws_api_gateway_stage.this.variables == tomap({ orders = "orders" }) &&
      aws_api_gateway_stage.this.cache_cluster_enabled == false &&
      aws_api_gateway_stage.this.xray_tracing_enabled == false
    )
    error_message = "The stage must be live, know the function and have neither cache nor tracing."
  }

  assert {
    condition = (
      aws_api_gateway_method_settings.default.method_path == "*/*" &&
      aws_api_gateway_method_settings.default.settings[0].throttling_rate_limit == 1000 &&
      aws_api_gateway_method_settings.default.settings[0].throttling_burst_limit == 500 &&
      aws_api_gateway_method_settings.default.settings[0].logging_level == "ERROR" &&
      aws_api_gateway_method_settings.default.settings[0].data_trace_enabled == false &&
      aws_api_gateway_method_settings.default.settings[0].metrics_enabled == false &&
      aws_api_gateway_method_settings.default.settings[0].caching_enabled == false
    )
    error_message = "Every route must have the default limit and error logs, and no cache."
  }

  assert {
    condition = (
      one(aws_cloudwatch_log_group.access).name == "/aws/apigateway/shop" &&
      one(aws_cloudwatch_log_group.access).retention_in_days == 30 &&
      one(aws_cloudwatch_log_group.execution).name == "API-Gateway-Execution-Logs_a1b2c3d4e5/live" &&
      one(aws_cloudwatch_log_group.execution).retention_in_days == 30
    )
    error_message = "Both logs must be on and kept for 30 days."
  }

  assert {
    condition = (
      one(aws_api_gateway_stage.this.access_log_settings).destination_arn == "arn:aws:logs:ca-central-1:123456789012:log-group:/aws/apigateway/shop" &&
      keys(jsondecode(one(aws_api_gateway_stage.this.access_log_settings).format)) == [
        "authorizerError",
        "httpMethod",
        "integrationErrorMessage",
        "integrationLatency",
        "requestId",
        "requestTime",
        "responseLatency",
        "responseLength",
        "routeKey",
        "sourceIp",
        "status",
        "wafError",
        "wafResponseCode",
      ]
    )
    error_message = "The access log must have the fields of api-gateway and the two of the web ACL, without path, query or token."
  }
}

run "lets_the_api_invoke_the_function" {
  command = plan

  assert {
    condition = (
      aws_lambda_permission.integration["orders"].statement_id == "shop-a1b2c3d4e5-integration-orders" &&
      aws_lambda_permission.integration["orders"].principal == "apigateway.amazonaws.com" &&
      aws_lambda_permission.integration["orders"].action == "lambda:InvokeFunction" &&
      aws_lambda_permission.integration["orders"].source_arn == "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5/*/*" &&
      aws_lambda_permission.integration["orders"].function_name == "arn:aws:lambda:ca-central-1:123456789012:function:orders"
    )
    error_message = "The permission must be of this API only, for the function of the integration."
  }
}

run "gives_the_addresses_and_identifiers_of_the_api" {
  command = plan

  assert {
    condition = (
      output.name == "shop" &&
      output.id == "a1b2c3d4e5" &&
      output.arn == "arn:aws:apigateway:ca-central-1::/restapis/a1b2c3d4e5" &&
      output.execution_arn == "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5" &&
      output.stage_name == "live"
    )
    error_message = "The outputs must identify the API and its stage."
  }

  assert {
    condition = (
      output.url == "https://a1b2c3d4e5.execute-api.ca-central-1.amazonaws.com/live" &&
      output.host == "a1b2c3d4e5.execute-api.ca-central-1.amazonaws.com"
    )
    error_message = "The URL of the address of AWS must carry the stage, and the host must not."
  }

  assert {
    condition = (
      output.domain_name == null &&
      output.domain_id == null &&
      output.dns_name == null &&
      output.zone_id == null &&
      output.vpc_link_id == null &&
      output.vpc_link_security_group_id == null &&
      output.client_key_ids == {}
    )
    error_message = "Without a domain, a link or a plan, their outputs must be empty."
  }

  assert {
    condition = (
      output.log_group_name == "/aws/apigateway/shop" &&
      output.log_group_arn == "arn:aws:logs:ca-central-1:123456789012:log-group:/aws/apigateway/shop"
    )
    error_message = "The outputs must name the log group of the access logs."
  }
}

run "passes_on_the_description_tags_and_settings_of_the_api" {
  command = plan

  variables {
    description                       = "Orders of the shop"
    tags                              = { Name = "shop", team = "orders" }
    ip_address_type                   = "dualstack"
    stage_name                        = "v1"
    stage_variables                   = { colour = "blue" }
    binary_media_types                = ["image/png"]
    minimum_compression_size_in_bytes = 1024
    xray_tracing                      = true
    detailed_metrics                  = true
    execute_api_endpoint              = false
    throttling                        = { rate_limit = 10 }
  }

  assert {
    condition = (
      aws_api_gateway_rest_api.this.description == "Orders of the shop" &&
      aws_api_gateway_rest_api.this.binary_media_types == tolist(["image/png"]) &&
      aws_api_gateway_rest_api.this.minimum_compression_size == "1024" &&
      aws_api_gateway_rest_api.this.disable_execute_api_endpoint &&
      aws_api_gateway_rest_api.this.endpoint_configuration[0].ip_address_type == "dualstack"
    )
    error_message = "The API must take what was asked."
  }

  assert {
    condition = (
      jsondecode(aws_api_gateway_rest_api_put.this.body).info.description == "Orders of the shop" &&
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-binary-media-types"] == ["image/png"] &&
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-minimum-compression-size"] == 1024 &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).servers[0]["x-amazon-apigateway-endpoint-configuration"].disableExecuteApiEndpoint
    )
    error_message = "The import must not undo what was asked."
  }

  assert {
    condition = (
      aws_api_gateway_stage.this.stage_name == "v1" &&
      aws_api_gateway_stage.this.variables == tomap({ orders = "orders", colour = "blue" }) &&
      aws_api_gateway_stage.this.xray_tracing_enabled &&
      one(aws_cloudwatch_log_group.execution).name == "API-Gateway-Execution-Logs_a1b2c3d4e5/v1" &&
      aws_api_gateway_method_settings.default.settings[0].metrics_enabled &&
      aws_api_gateway_method_settings.default.settings[0].throttling_rate_limit == 10 &&
      aws_api_gateway_method_settings.default.settings[0].throttling_burst_limit == 500
    )
    error_message = "The stage must take what was asked."
  }

  assert {
    condition = (
      aws_api_gateway_rest_api.this.tags == tomap({ Name = "shop", team = "orders" }) &&
      aws_api_gateway_stage.this.tags == tomap({ Name = "shop", team = "orders" }) &&
      one(aws_cloudwatch_log_group.access).tags == tomap({ Name = "shop", team = "orders" }) &&
      one(aws_cloudwatch_log_group.execution).tags == tomap({ Name = "shop", team = "orders" })
    )
    error_message = "The API, the stage and the log groups must have exactly the given tags."
  }
}

# A KMS key of the caller is left out of the apply of the examples as a security boundary: the test role creates
# no key.
run "keeps_the_logs_as_asked" {
  command = plan

  variables {
    access_logs    = { retention_in_days = 7, kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555", format = "$context.requestId" }
    execution_logs = { level = "INFO", write_bodies = true }
  }

  assert {
    condition = (
      one(aws_cloudwatch_log_group.access).retention_in_days == 7 &&
      one(aws_cloudwatch_log_group.execution).retention_in_days == 7 &&
      one(aws_cloudwatch_log_group.access).kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" &&
      one(aws_cloudwatch_log_group.execution).kms_key_id == one(aws_cloudwatch_log_group.access).kms_key_id &&
      one(aws_api_gateway_stage.this.access_log_settings).format == "$context.requestId"
    )
    error_message = "Both log groups must take the retention and the key, and the access log, the format."
  }

  assert {
    condition = (
      aws_api_gateway_method_settings.default.settings[0].logging_level == "INFO" &&
      aws_api_gateway_method_settings.default.settings[0].data_trace_enabled
    )
    error_message = "The execution log must have the asked level and the bodies."
  }
}

run "turns_the_logs_off" {
  command = plan

  variables {
    access_logs    = { enabled = false }
    execution_logs = { level = "OFF" }
  }

  assert {
    condition = (
      length(aws_cloudwatch_log_group.access) == 0 &&
      length(aws_cloudwatch_log_group.execution) == 0 &&
      length(aws_api_gateway_stage.this.access_log_settings) == 0 &&
      aws_api_gateway_method_settings.default.settings[0].logging_level == "OFF" &&
      output.log_group_name == null &&
      output.log_group_arn == null
    )
    error_message = "With the logs off, there must be neither a log group nor a destination."
  }
}

run "rejects_a_limit_of_zero_requests_a_second" {
  command = plan

  variables {
    throttling = { rate_limit = 0 }
  }

  expect_failures = [var.throttling]
}

run "rejects_a_burst_of_zero" {
  command = plan

  variables {
    throttling = { burst_limit = 0 }
  }

  expect_failures = [var.throttling]
}

run "rejects_a_stage_variable_with_a_hyphen" {
  command = plan

  variables {
    stage_variables = { "my-colour" = "blue" }
  }

  expect_failures = [var.stage_variables]
}

run "rejects_a_stage_variable_of_more_than_512_characters" {
  command = plan

  variables {
    stage_variables = { colour = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" }
  }

  expect_failures = [var.stage_variables]
}

run "rejects_a_stage_variable_without_a_value" {
  command = plan

  variables {
    stage_variables = { colour = null }
  }

  expect_failures = [var.stage_variables]
}

# The module writes the variable of the VPC link and one for each function.
run "rejects_the_stage_variable_of_the_vpc_link" {
  command = plan

  variables {
    stage_variables = { vpc_link_id = "vl1" }
  }

  expect_failures = [var.stage_variables]
}

run "rejects_the_stage_variable_of_a_function" {
  command = plan

  variables {
    integrations    = { "my-orders" = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } } }
    routes          = { "GET /orders" = { integration = "my-orders", authorization = "iam" } }
    stage_variables = { my_orders = "other" }
  }

  expect_failures = [var.stage_variables]
}

run "rejects_a_compression_from_a_negative_size" {
  command = plan

  variables {
    minimum_compression_size_in_bytes = -1
  }

  expect_failures = [var.minimum_compression_size_in_bytes]
}

run "rejects_a_compression_from_more_than_10_mb" {
  command = plan

  variables {
    minimum_compression_size_in_bytes = 10485761
  }

  expect_failures = [var.minimum_compression_size_in_bytes]
}

run "rejects_a_compression_from_a_fraction_of_a_byte" {
  command = plan

  variables {
    minimum_compression_size_in_bytes = 0.5
  }

  expect_failures = [var.minimum_compression_size_in_bytes]
}

run "takes_the_longest_stage_variable_and_compresses_from_the_first_byte" {
  command = plan

  variables {
    stage_variables                   = { colour = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb" }
    minimum_compression_size_in_bytes = 0
  }

  assert {
    condition = (
      length(aws_api_gateway_stage.this.variables["colour"]) == 512 &&
      jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-minimum-compression-size"] == 0
    )
    error_message = "The stage and the document must take what was asked."
  }
}

run "takes_the_longest_name_and_stage_name" {
  command = plan

  variables {
    name       = "shop-0123456789_0123456789_0123456789_0123456789_0123456789-ABCD"
    stage_name = "live-0123456789_0123456789_0123456789_0123456789_0123456789_0123456789_0123456789_0123456789_0123456789_0123456789_0123456789-AB"
  }

  assert {
    condition     = length(aws_api_gateway_rest_api.this.name) == 64 && length(aws_api_gateway_stage.this.stage_name) == 128
    error_message = "The API and its stage must take the longest names."
  }
}

run "rejects_a_name_with_other_characters" {
  command = plan

  variables {
    name = "my.shop"
  }

  expect_failures = [var.name]
}

run "rejects_an_empty_name" {
  command = plan

  variables {
    name = ""
  }

  expect_failures = [var.name]
}

run "rejects_a_name_of_65_characters" {
  command = plan

  variables {
    name = "shop-0123456789_0123456789_0123456789_0123456789_0123456789-ABCDE"
  }

  expect_failures = [var.name]
}

run "rejects_a_stage_name_with_other_characters" {
  command = plan

  variables {
    stage_name = "v1.0"
  }

  expect_failures = [var.stage_name]
}

run "rejects_a_stage_name_of_129_characters" {
  command = plan

  variables {
    stage_name = "live-0123456789_0123456789_0123456789_0123456789_0123456789_0123456789_0123456789_0123456789_0123456789_0123456789_0123456789-ABC"
  }

  expect_failures = [var.stage_name]
}

run "rejects_a_retention_that_cloudwatch_does_not_have" {
  command = plan

  variables {
    access_logs = { retention_in_days = 2 }
  }

  expect_failures = [var.access_logs]
}

run "rejects_the_alias_of_a_key" {
  command = plan

  variables {
    access_logs = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:alias/logs" }
  }

  expect_failures = [var.access_logs]
}

run "rejects_a_format_without_the_request_id" {
  command = plan

  variables {
    access_logs = { format = "$context.status" }
  }

  expect_failures = [var.access_logs]
}

run "takes_a_format_of_3_kb_and_keeps_the_logs_forever" {
  command = plan

  variables {
    access_logs = { format = "$context.requestId${join("", [for i in range(1018) : "abc"])}", retention_in_days = 0 }
  }

  assert {
    condition = (
      length(one(aws_api_gateway_stage.this.access_log_settings).format) == 3072 &&
      one(aws_cloudwatch_log_group.access).retention_in_days == 0
    )
    error_message = "A format of 3 KB must be taken, and logs may be kept forever."
  }
}

run "rejects_a_format_of_more_than_3_kb" {
  command = plan

  variables {
    access_logs = { format = "$context.requestId${join("", [for i in range(1018) : "abc"])}x" }
  }

  expect_failures = [var.access_logs]
}

run "rejects_a_level_that_aws_does_not_have" {
  command = plan

  variables {
    execution_logs = { level = "DEBUG" }
  }

  expect_failures = [var.execution_logs]
}

run "rejects_bodies_in_a_log_that_is_off" {
  command = plan

  variables {
    execution_logs = { level = "OFF", write_bodies = true }
  }

  expect_failures = [var.execution_logs]
}

run "takes_every_type_of_gateway_response" {
  command = plan

  variables {
    gateway_responses = {
      ACCESS_DENIED                  = {},
      API_CONFIGURATION_ERROR        = {},
      AUTHORIZER_CONFIGURATION_ERROR = {},
      AUTHORIZER_FAILURE             = {},
      BAD_REQUEST_BODY               = {},
      BAD_REQUEST_PARAMETERS         = {},
      DEFAULT_4XX                    = {},
      DEFAULT_5XX                    = {},
      EXPIRED_TOKEN                  = {},
      INTEGRATION_FAILURE            = {},
      INTEGRATION_TIMEOUT            = {},
      INVALID_API_KEY                = {},
      INVALID_SIGNATURE              = {},
      MISSING_AUTHENTICATION_TOKEN   = {},
      QUOTA_EXCEEDED                 = {},
      REQUEST_TOO_LARGE              = {},
      RESOURCE_NOT_FOUND             = {},
      THROTTLED                      = {},
      UNAUTHORIZED                   = {},
      UNSUPPORTED_MEDIA_TYPE         = {},
      WAF_FILTERED                   = {}
    }
  }

  assert {
    condition     = length(keys(jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-gateway-responses"])) == 21
    error_message = "Each type of AWS must be taken."
  }
}

run "rejects_a_type_of_gateway_response_that_aws_does_not_have" {
  command = plan

  variables {
    gateway_responses = { THROTTLE = { status_code = 503 } }
  }

  expect_failures = [var.gateway_responses]
}

run "rejects_a_policy_that_is_no_json" {
  command = plan

  variables {
    policy = { json = "Allow" }
  }

  expect_failures = [var.policy]
}

run "rejects_a_policy_without_a_statement" {
  command = plan

  variables {
    policy = { json = "{\"Version\":\"2012-10-17\"}" }
  }

  expect_failures = [var.policy]
}

run "rejects_a_policy_without_its_document" {
  command = plan

  variables {
    policy = { json = null }
  }

  expect_failures = [var.policy]
}
