locals {
  # What each integration becomes. A function of this account is named by a stage variable, so that the document
  # stays known when the function is new.
  function_uris = { for key, integration in var.integrations : key => format(
    "arn:%s:apigateway:%s:lambda:path/2015-03-31/functions/arn:%s:lambda:%s:%s:function:$${stageVariables.%s}/invocations",
    local.partition,
    local.region,
    local.partition,
    local.region,
    local.account_id,
    local.stage_variable[key],
  ) if integration.lambda != null }

  destinations = { for key, integration in var.integrations : key => jsondecode(
    jsonencode({ type = "aws_proxy", httpMethod = "POST", uri = local.function_uris[key] })
  ) if integration.lambda != null }

  # What each route becomes.
  all_routes = { for key, route in var.routes : key => merge(route, {
    method        = split(" ", key)[0]
    path          = split(" ", key)[1]
    authorization = route.authorization == "public" ? null : route.authorization
  }) }

  operations = { for key, route in local.all_routes : key => {
    responses  = {}
    parameters = []
    security   = [for scheme in route.authorization[*] : { (scheme) = route.scopes }]
    "x-amazon-apigateway-integration" = merge(
      { passthroughBehavior = "when_no_match", timeoutInMillis = floor(var.integrations[route.integration].timeout_in_seconds * 1000 + 0.5) },
      local.destinations[route.integration],
    )
  } }

  # The document.
  security_schemes = {
    iam     = { type = "apiKey", name = "Authorization", in = "header", "x-amazon-apigateway-authtype" = "awsSigv4" }
    api_key = { type = "apiKey", name = "x-api-key", in = "header" }
  }

  body = jsonencode(merge(
    {
      openapi = "3.0.1"
      info    = merge({ title = var.name, version = "1.0" }, { for name in ["description"] : name => var.description if var.description != "" })
      servers = [{
        url                                          = "/"
        "x-amazon-apigateway-endpoint-configuration" = { disableExecuteApiEndpoint = local.closed_endpoint }
      }]
      paths = { for path in distinct([for route in local.all_routes : route.path]) : path => {
        for key, route in local.all_routes : lower(route.method) => local.operations[key] if route.path == path
      } }
      components                                 = { securitySchemes = local.security_schemes }
      "x-amazon-apigateway-api-key-source"       = "HEADER"
      "x-amazon-apigateway-security-policy"      = local.security_policy
      "x-amazon-apigateway-endpoint-access-mode" = "BASIC"
    },
    { for name in ["x-amazon-apigateway-binary-media-types"] : name => var.binary_media_types if length(var.binary_media_types) > 0 },
    { for name in ["x-amazon-apigateway-minimum-compression-size"] : name => var.minimum_compression_size_in_bytes if var.minimum_compression_size_in_bytes != null },
  ))
}

# The whole document each time: what an import does not carry goes back to the default of AWS, and the provider
# applies nothing again after it.
resource "aws_api_gateway_rest_api_put" "this" {
  rest_api_id      = aws_api_gateway_rest_api.this.id
  body             = local.body
  fail_on_warnings = var.contract == null ? true : var.contract.fail_on_warnings
}
