locals {
  # What each integration becomes. A function of this account is named by a stage variable, so that the document
  # stays known when the function is new. One of another account goes by its ARN, which AWS takes in no variable.
  function_uris = { for key, integration in var.integrations : key => format(
    "arn:%s:apigateway:%s:lambda:path/%s/functions/%s/%s",
    local.partition,
    local.region,
    integration.response_streaming ? "2021-11-15" : "2015-03-31",
    integration.lambda.permission ? "arn:${local.partition}:lambda:${local.region}:${local.account_id}:function:$${stageVariables.${local.stage_variable[key]}}" : integration.lambda.arn,
    integration.response_streaming ? "response-streaming-invocations" : "invocations",
  ) if integration.lambda != null }

  # The syntax of the values is the one of the api-gateway module, translated. The path of a request to a load
  # balancer is part of its address.
  request_parameters = { for key, integration in var.integrations : key => {
    for name, value in integration.request_parameters : "integration.request.${trimprefix(name, "overwrite:")}" =>
    startswith(value, "$request.") ? "method.request.${trimprefix(value, "$request.")}" :
    startswith(value, "$context.") || startswith(value, "$stageVariables.") ? trimprefix(value, "$") :
    "'${value}'"
    if name != "overwrite:path"
  } }
  # "/v1/$request.path.id" becomes "/v1/{id}".
  own_paths = { for key, integration in var.integrations : key => replace(replace(
    integration.request_parameters["overwrite:path"], "/\\$\\{request\\.path\\.([^}]+)\\}/", "{$1}"),
  "/\\$request\\.path\\.([0-9A-Za-z._-]+)/", "{$1}") if contains(keys(integration.request_parameters), "overwrite:path") }

  # Each one as a text of JSON, because they have different shapes.
  destinations = { for key, integration in var.integrations : key => jsondecode(
    integration.lambda != null ? jsonencode({ type = "aws_proxy", httpMethod = "POST", uri = local.function_uris[key] }) :
    integration.load_balancer != null ? jsonencode({
      type              = "http_proxy"
      connectionType    = "VPC_LINK"
      connectionId      = "$${stageVariables.vpc_link_id}"
      integrationTarget = replace(join("/", slice(split("/", integration.load_balancer.listener_arn), 0, 4)), ":listener/", ":loadbalancer/")
      # Without a name on a certificate, the host is only a header for the load balancer.
      uri = integration.load_balancer.server_name == null ? "http://${var.name}:${integration.load_balancer.port}" : "https://${integration.load_balancer.server_name}:${integration.load_balancer.port}"
    }) :
    integration.http != null ? jsonencode({ type = "http_proxy", uri = integration.http.url }) :
    jsonencode({
      type = "mock"
      # In an API that takes every type as binary, AWS reads a text as base64, unless the document says what it is.
      contentHandling     = "CONVERT_TO_TEXT"
      passthroughBehavior = "when_no_templates"
      requestTemplates    = { "application/json" = "{\"statusCode\": ${integration.mock.status_code}}" }
      responses = { default = {
        statusCode      = tostring(integration.mock.status_code)
        contentHandling = "CONVERT_TO_TEXT"
        responseParameters = merge(
          { for header, value in local.answer_headers : "method.response.header.${header}" => "'${value}'" },
          { for header, value in integration.mock.headers : "method.response.header.${header}" => "'${value}'" },
        )
        responseTemplates = { (try([for header, value in integration.mock.headers : value if lower(header) == "content-type"][0], "application/json")) = "${local.echo_origin}${integration.mock.body}" }
      } }
    })
  ) }

  # What each route becomes. A public one asks for no authorizer.
  named_routes  = { for key, route in var.routes : key => merge(route, { authorization = route.authorization == "public" ? null : route.authorization }) }
  listed_routes = { for key, route in local.named_routes : key => merge(route, { method = split(" ", key)[0], path = split(" ", key)[1] }) if key != "$default" }

  # A REST API has no $default: a request to a path that exists, with a method that does not, is refused. So
  # $default becomes ANY on every node of the tree of paths that has none, and on what is below each node.
  nodes = distinct(concat(["/"], flatten([
    for route in local.listed_routes : [
      for depth in range(1, length(split("/", trimprefix(route.path, "/"))) + 1) : "/${join("/", slice(split("/", trimprefix(route.path, "/")), 0, depth))}"
    ]
  ])))
  # A node takes only one variable below it.
  nodes_with_variable_child = distinct([
    for node in local.nodes : "/${join("/", slice(split("/", trimprefix(node, "/")), 0, length(split("/", trimprefix(node, "/"))) - 1))}"
    if startswith(element(split("/", node), length(split("/", node)) - 1), "{")
  ])
  default_paths = concat(
    [for node in local.nodes : node if !contains(keys(local.listed_routes), "ANY ${node}")],
    [for node in local.nodes : "${node == "/" ? "" : node}/{proxy+}" if !contains(local.nodes_with_variable_child, node) && !endswith(node, "+}")],
  )
  all_routes = merge(
    local.listed_routes,
    merge([for path in local.default_paths : { for key, route in local.named_routes : "ANY ${path}" => merge(route, { method = "ANY", path = path }) if key == "$default" }]...),
  )

  path_parameters = { for key, route in local.all_routes : key => [for match in regexall("\\{([^}+]+)\\+?\\}", route.path) : match[0]] }

  request_mappings = { for key, route in local.all_routes : key => merge(
    # The path of the caller is the path at the load balancer, and fills the braces of a public URL.
    { for name in local.path_parameters[key] : "integration.request.path.${name}" => "method.request.path.${name}"
    if strcontains(try(local.own_paths[route.integration], var.integrations[route.integration].http.url, var.integrations[route.integration].load_balancer == null ? "" : replace(route.path, "+}", "}")), "{${name}}") },
    local.request_parameters[route.integration],
  ) }

  # What the answers in the cache are kept by: the path and what the route says.
  cache_keys = { for key, route in local.all_routes : key => route.cache == null ? [] : distinct(concat(
    [for name in local.path_parameters[key] : "method.request.path.${name}"],
    [for source in route.cache.key_parameters : "method.request.${trimprefix(source, "$request.")}"],
  )) }

  # A parameter only reaches a mapping or the key of the cache when the operation declares it.
  cited_parameters = { for key, route in local.all_routes : key => distinct(concat(
    [for name in local.path_parameters[key] : "path.${name}"],
    [for value in values(local.request_mappings[key]) : trimprefix(value, "method.request.") if can(regex("^method\\.request\\.(header|querystring)\\.", value))],
    [for value in local.cache_keys[key] : trimprefix(value, "method.request.")],
  )) }

  operations = { for key, route in local.all_routes : key => { for field, value in {
    responses = { for mock in var.integrations[route.integration].mock[*] : tostring(mock.status_code) => {
      description = "Fixed answer"
      headers     = { for name in concat(keys(local.answer_headers), keys(mock.headers)) : name => { schema = { type = "string" } } }
    } }
    parameters = [for cited in local.cited_parameters[key] : {
      name     = join(".", slice(split(".", cited), 1, length(split(".", cited))))
      in       = split(".", cited)[0] == "querystring" ? "query" : split(".", cited)[0]
      required = startswith(cited, "path.")
      schema   = { type = "string" }
    }]
    security                   = [for scheme in route.authorization[*] : { (scheme) = route.scopes }]
    "x-amazon-apigateway-auth" = { type = "NONE" }
    "x-amazon-apigateway-integration" = merge(
      { httpMethod = route.method, passthroughBehavior = "when_no_match", timeoutInMillis = floor(var.integrations[route.integration].timeout_in_seconds * 1000 + 0.5) },
      local.destinations[route.integration],
      { for name in ["uri"] : name => "${local.destinations[route.integration].uri}${lookup(local.own_paths, route.integration, replace(route.path, "+}", "}"))}" if var.integrations[route.integration].load_balancer != null },
      { for name in ["requestParameters"] : name => local.request_mappings[key] if length(local.request_mappings[key]) > 0 },
      { for name in ["responseTransferMode"] : name => "STREAM" if var.integrations[route.integration].response_streaming },
      { for name in ["cacheKeyParameters"] : name => local.cache_keys[key] if route.cache != null },
    )
  } : field => value if field != "x-amazon-apigateway-auth" || route.authorization == null } }

  # The preflight of a browser, and the headers that answers of the API itself carry to a page of another origin.
  cors_headers = var.cors == null ? {} : { for name, value in {
    "Access-Control-Allow-Origin"      = var.cors.allow_origins[0]
    "Access-Control-Allow-Methods"     = join(",", var.cors.allow_methods)
    "Access-Control-Allow-Headers"     = join(",", var.cors.allow_headers)
    "Access-Control-Max-Age"           = try(tostring(var.cors.max_age_in_seconds), "")
    "Access-Control-Allow-Credentials" = var.cors.allow_credentials ? "true" : ""
    "Vary"                             = length(var.cors.allow_origins) > 1 ? "Origin" : ""
  } : name => value if value != null && value != "" }

  # One origin is written as it is. Of several, the template takes the one of the page.
  echo_origin = var.cors == null ? "" : length(var.cors.allow_origins) == 1 ? "" : join("", concat(
    # A browser sends Origin, or origin over HTTP/2, and a template tells one from the other.
    ["#set($origin = $input.params().header.get('Origin'))#if(!$origin || $origin == '')#set($origin = $input.params().header.get('origin'))#end"],
    [for origin in var.cors.allow_origins : "#if($origin == '${origin}')#set($context.responseOverride.header.Access-Control-Allow-Origin = $origin)#end"],
  ))

  preflight = { for name in ["options"] : name => {
    summary = "Preflight of a browser"
    responses = { "200" = {
      description = "What pages of other origins may do"
      headers     = { for header in keys(local.cors_headers) : header => { schema = { type = "string" } } }
    } }
    "x-amazon-apigateway-integration" = {
      type = "mock"
      # In an API that takes every type as binary, AWS reads a text as base64, unless the document says what it is.
      contentHandling     = "CONVERT_TO_TEXT"
      passthroughBehavior = "when_no_templates"
      requestTemplates    = { "application/json" = "{\"statusCode\": 200}" }
      responses = { default = {
        statusCode         = "200"
        contentHandling    = "CONVERT_TO_TEXT"
        responseParameters = { for header, value in local.cors_headers : "method.response.header.${header}" => "'${value}'" }
        responseTemplates  = { "application/json" = local.echo_origin }
      } }
    }
  } if var.cors != null }

  # What an answer of the API itself carries to a page of another origin: there is no code of the caller to add it.
  answer_headers = { for header, value in merge(
    local.cors_headers,
    { for name in ["Access-Control-Expose-Headers"] : name => join(",", var.cors.expose_headers) if var.cors == null ? false : length(var.cors.expose_headers) > 0 },
  ) : header => value if !contains(["Access-Control-Allow-Methods", "Access-Control-Allow-Headers", "Access-Control-Max-Age"], header) }

  # The errors that API Gateway answers by itself also reach the page. AWS takes no condition there, so with several
  # origins an error echoes whichever asked.
  gateway_responses = { for type in distinct(concat(var.cors == null ? [] : ["DEFAULT_4XX", "DEFAULT_5XX"], keys(var.gateway_responses))) : type => {
    for name, value in {
      statusCode = try(tostring(var.gateway_responses[type].status_code), null)
      responseParameters = merge(
        { for header, value in local.answer_headers : "gatewayresponse.header.${header}" =>
        header == "Access-Control-Allow-Origin" && length(var.cors.allow_origins) > 1 ? "method.request.header.origin" : "'${value}'" },
        { for header, value in try(var.gateway_responses[type].headers, {}) : "gatewayresponse.header.${header}" => "'${value}'" },
      )
      responseTemplates = { "application/json" = coalesce(try(var.gateway_responses[type].body, null), "{\"message\":$context.error.messageString}") }
    } : name => value if value != null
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
      # A declared OPTIONS takes the place of the preflight.
      paths = { for path in distinct([for route in local.all_routes : route.path]) : path => merge(
        local.preflight,
        { for key, route in local.all_routes : (route.method == "ANY" ? "x-amazon-apigateway-any-method" : lower(route.method)) => local.operations[key] if route.path == path },
      ) }
      components                                 = { securitySchemes = local.security_schemes }
      "x-amazon-apigateway-api-key-source"       = "HEADER"
      "x-amazon-apigateway-security-policy"      = local.security_policy
      "x-amazon-apigateway-endpoint-access-mode" = "BASIC"
      "x-amazon-apigateway-gateway-responses"    = local.gateway_responses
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
