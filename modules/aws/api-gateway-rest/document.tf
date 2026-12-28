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
  # "/v1/$request.path.id" becomes "/v1/{id}". A $request.path with no name is the whole path of the caller, which only
  # each route knows.
  own_paths = { for key, integration in var.integrations : key => replace(replace(
    integration.request_parameters["overwrite:path"], "/\\$\\{request\\.path\\.([^}]+)\\}/", "{$1}"),
  "/\\$request\\.path\\.([0-9A-Za-z._-]+)/", "{$1}") if contains(keys(integration.request_parameters), "overwrite:path") }

  # What each action of a service receives.
  # The parameters have the names of the api-gateway module, and the first ones are required.
  service_actions = {
    "AppConfig-GetConfiguration"       = { uri = "appconfig:path/applications/{Application}/environments/{Environment}/configurations/{Configuration}", target = "", version = "", required = ["Application", "ClientId", "Configuration", "Environment"], optional = ["ClientConfigurationVersion"] }
    "EventBridge-PutEvents"            = { uri = "events:action/PutEvents", target = "AWSEvents.PutEvents", version = "1.1", required = ["Detail", "DetailType", "Source"], optional = ["EventBusName", "Resources", "Time", "TraceHeader"] }
    "Kinesis-PutRecord"                = { uri = "kinesis:action/PutRecord", target = "Kinesis_20131202.PutRecord", version = "1.1", required = ["Data", "PartitionKey", "StreamName"], optional = ["ExplicitHashKey", "SequenceNumberForOrdering"] }
    "SQS-DeleteMessage"                = { uri = "sqs:path/", target = "AmazonSQS.DeleteMessage", version = "1.0", required = ["QueueUrl", "ReceiptHandle"], optional = [] }
    "SQS-PurgeQueue"                   = { uri = "sqs:path/", target = "AmazonSQS.PurgeQueue", version = "1.0", required = ["QueueUrl"], optional = [] }
    "SQS-ReceiveMessage"               = { uri = "sqs:path/", target = "AmazonSQS.ReceiveMessage", version = "1.0", required = ["QueueUrl"], optional = ["AttributeNames", "MaxNumberOfMessages", "MessageAttributeNames", "ReceiveRequestAttemptId", "VisibilityTimeout", "WaitTimeSeconds"] }
    "SQS-SendMessage"                  = { uri = "sqs:path/", target = "AmazonSQS.SendMessage", version = "1.0", required = ["MessageBody", "QueueUrl"], optional = ["DelaySeconds", "MessageAttributes", "MessageDeduplicationId", "MessageGroupId", "MessageSystemAttributes"] }
    "StepFunctions-StartExecution"     = { uri = "states:action/StartExecution", target = "AWSStepFunctions.StartExecution", version = "1.0", required = ["StateMachineArn"], optional = ["Input", "Name", "TraceHeader"] }
    "StepFunctions-StartSyncExecution" = { uri = "states:action/StartSyncExecution", target = "AWSStepFunctions.StartSyncExecution", version = "1.0", required = ["StateMachineArn"], optional = ["Input", "Name", "TraceHeader"] }
    "StepFunctions-StopExecution"      = { uri = "states:action/StopExecution", target = "AWSStepFunctions.StopExecution", version = "1.0", required = ["ExecutionArn"], optional = ["Cause", "Error"] }
  }

  # What is not here is text.
  parameter_kinds = {
    AttributeNames    = "json", Data = "bytes", DelaySeconds = "number", MaxNumberOfMessages = "number", MessageAttributeNames = "json",
    MessageAttributes = "json", MessageSystemAttributes = "json", Resources = "json", Time = "number", VisibilityTimeout = "number", WaitTimeSeconds = "number",
  }

  # Each value in pieces: what is constant and what comes from the request. A parameter with no value, such as one of a
  # variable that is null, is one that was left out.
  service_pieces = { for key, integration in var.integrations : key => {
    for name, value in integration.service.parameters : name => regexall(
      "\\$\\{(?:request|context|stageVariables)\\.[^}]+\\}|[^$]+|\\$",
      can(regex("^\\$(request|context|stageVariables)\\.", value)) ? "$${${trimprefix(value, "$")}}" : value,
    ) if value != null
  } if integration.service == null ? false : integration.service.subtype == null ? false : integration.service.subtype != "AppConfig-GetConfiguration" }

  # A claim of a jwt authorizer comes as JSON, with quotes, and every other value as plain text. Taking one for the
  # other would let a caller write fields of the action, so each kind of route has its own template.
  service_fields = { for key, pieces in local.service_pieces : key => { for kind in ["jwt", "other"] : kind => [
    for index, name in concat(
      local.service_actions[var.integrations[key].service.subtype].required,
      [for name in local.service_actions[var.integrations[key].service.subtype].optional : name if contains(keys(pieces), name)],
      ) : {
      name     = startswith(var.integrations[key].service.subtype, "StepFunctions-") ? "${lower(substr(name, 0, 1))}${substr(name, 1, -1)}" : name
      kind     = lookup(local.parameter_kinds, name, "text")
      optional = contains(local.service_actions[var.integrations[key].service.subtype].optional, name) && length(pieces[name]) == 1 && startswith(pieces[name][0], "$${")
      parts = [for position, piece in pieces[name] : {
        id = "${index}_${position}"
        source = (
          !startswith(piece, "$${") ? "constant" :
          piece == "$${request.body}" ? "body" :
          startswith(piece, "$${request.body.") ? "json" :
          startswith(piece, "$${request.") ? split(".", piece)[1] :
          kind == "jwt" && startswith(piece, "$${context.authorizer.claims.") ? "claim" : "variable"
        )
        value = (
          startswith(piece, "$${request.body.") ? "$.${trimsuffix(trimprefix(piece, "$${request.body."), "}")}" :
          startswith(piece, "$${request.") ? trimsuffix(join(".", slice(split(".", piece), 2, length(split(".", piece)))), "}") :
          startswith(piece, "$${") ? trimsuffix(trimprefix(piece, "$${"), "}") :
          # A "$" splits a constant into several pieces, so the template joins them before it writes them in base64.
          lookup(local.parameter_kinds, name, "text") == "bytes" ? piece :
          # As JSON writes them by code, so that the template takes no constant for a variable, a directive or an escape.
          replace(replace(replace(
            lookup(local.parameter_kinds, name, "text") == "text" ? trimsuffix(trimprefix(jsonencode(piece), "\""), "\"") : piece,
          "\\\\", "\\u005c"), "$", "\\u0024"), "#", "\\u0023")
        )
      }]
    }
  ] } }

  service_templates = { for key, kinds in local.service_fields : key => { for kind, fields in kinds : kind => templatefile("${path.module}/service.vtl.tftpl", {
    entries = var.integrations[key].service.subtype == "EventBridge-PutEvents"
    fields  = fields
  }) } }

  # AppConfig takes no body: the parameters are in its address.
  configuration_parameters = { Application = "path.Application", ClientConfigurationVersion = "querystring.client_configuration_version", ClientId = "querystring.client_id", Configuration = "path.Configuration", Environment = "path.Environment" }

  service_mappings = { for key, integration in var.integrations : key => (
    integration.service.subtype == "AppConfig-GetConfiguration" ? { for name, value in integration.service.parameters : "integration.request.${local.configuration_parameters[name]}" =>
      startswith(value, "$request.") ? "method.request.${trimprefix(value, "$request.")}" :
      startswith(value, "$context.") || startswith(value, "$stageVariables.") ? trimprefix(value, "$") :
      "'${value}'"
      if value != null && contains(keys(local.configuration_parameters), name) } : {
      for name, value in {
        Content-Type = "'application/x-amz-json-${local.service_actions[integration.service.subtype].version}'"
        X-Amz-Target = "'${local.service_actions[integration.service.subtype].target}'"
      } : "integration.request.header.${name}" => value
    }
  ) if integration.service == null ? false : integration.service.subtype != null }

  service_uris = { for key, integration in var.integrations : key => format("arn:%s:apigateway:%s:%s%s",
    local.partition,
    try(coalesce(integration.service.parameters["Region"]), local.region),
    integration.service.subtype == null ? integration.service.action : local.service_actions[integration.service.subtype].uri,
    try(startswith(integration.service.subtype, "SQS-"), false) ? join("/", slice(split("/", integration.service.parameters["QueueUrl"]), 3, 5)) : "",
  ) if integration.service != null }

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
    integration.service != null ? jsonencode(merge(
      {
        type                = "aws"
        httpMethod          = integration.service.subtype == "AppConfig-GetConfiguration" ? "GET" : integration.service.method
        uri                 = local.service_uris[key]
        credentials         = integration.service.role_arn
        passthroughBehavior = integration.service.subtype == "AppConfig-GetConfiguration" || (integration.service.subtype == null && integration.service.template == null) ? "when_no_match" : "never"
        requestParameters   = try(local.service_mappings[key], {})
        # The answer of a service is text, or an API that takes every type as binary would read it as base64.
        responses = { for status, code in { default = "200", "4\\d{2}" = "400", "5\\d{2}" = "502" } : status => merge(
          { statusCode = code, contentHandling = "CONVERT_TO_TEXT" },
          { for name in ["responseParameters"] : name => { for header, value in local.answer_headers : "method.response.header.${header}" => "'${value}'" } if length(local.answer_headers) > 0 },
          # The error of a service may carry ARNs and the number of the account.
          { for name in ["responseTemplates"] : name => { "application/json" = "${local.echo_origin}${status == "default" ? "$input.body" : code == "400" ? "{\"message\":\"Bad Request\"}" : "{\"message\":\"Bad Gateway\"}"}" } if status != "default" || local.echo_origin != "" },
        ) }
      },
      { for name in ["requestTemplates"] : name => { for type in integration.service.content_types : type => integration.service.template } if integration.service.template != null },
    )) :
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

  # Annotated, or validated against its schemas, the document goes to AWS whole, with what the module adds.
  # Otherwise only its routes do, so that any OpenAPI 3 document is taken.
  whole = var.contract == null ? false : var.contract.validation != null || strcontains(var.contract.openapi, "x-amazon-apigateway-")

  # The schemes of the document that ask for the key of a client, and for no authorizer. api_key is the name AWS
  # exports it with.
  key_schemes = concat(["api_key"], [
    for name, scheme in try(merge(local.document.components.securitySchemes, {}), {}) : name
    if try(scheme.type == "apiKey" && lower(scheme.name) == "x-api-key", false) && !contains(concat(["iam"], keys(var.authorizers)), name)
  ])

  contract_routes = { for key, operation in local.contract_operations : key => {
    integration = operation.settings.integration == null ? var.contract.integration : operation.settings.integration
    # Two authorizers are refused by the variable: a route never ends up open because of them.
    authorization    = one(distinct([for scheme in flatten([for requirement in operation.security : keys(requirement)]) : scheme if !contains(local.key_schemes, scheme)]))
    scopes           = try(distinct(compact(flatten([for requirement in operation.security : [for scheme, scopes in requirement : scopes if !contains(local.key_schemes, scheme)]]))), [])
    api_key_required = operation.settings.api_key_required || anytrue([for scheme in flatten([for requirement in operation.security : keys(requirement)]) : contains(local.key_schemes, scheme)])
    cache            = operation.settings.cache
  } }

  # What each route becomes. A public one asks for no authorizer.
  named_routes = merge(
    { for key, route in var.routes : key => merge(route, { authorization = route.authorization == "public" ? null : route.authorization }) },
    { for key, route in local.contract_routes : key => route if !local.contract_operations[key].annotated },
  )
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

  # The path of each route as an address writes it, with no + in the braces.
  caller_paths = { for key, route in local.all_routes : key => replace(route.path, "+}", "}") }

  # The path that a load balancer is asked: the one of the caller, or the one of overwrite:path, which starts with one
  # slash.
  balancer_paths = { for key, route in local.all_routes : key => replace(replace(
    lookup(local.own_paths, route.integration, local.caller_paths[key]),
    "/\\$\\{request\\.path\\}|\\$request\\.path\\b/", local.caller_paths[key],
  ), "/^/*/", "/") if var.integrations[route.integration].load_balancer != null }

  request_mappings = { for key, route in local.all_routes : key => merge(
    try(local.destinations[route.integration].requestParameters, {}),
    # The path of the caller is the path at the load balancer, and fills the braces of a public URL.
    { for name in local.path_parameters[key] : "integration.request.path.${name}" => "method.request.path.${name}"
    if strcontains(try(local.balancer_paths[key], var.integrations[route.integration].http.url, ""), "{${name}}") },
    local.request_parameters[route.integration],
  ) }

  # The names in braces in the address of a destination that no parameter of the path of the route fills. A "${...}"
  # is a variable of the stage, which the stage fills.
  unfilled_braces = distinct(flatten([for key, route in local.all_routes : [
    for match in regexall("\\{([^{}]+)\\}", replace(try(local.balancer_paths[key], var.integrations[route.integration].http.url, ""), "/\\$\\{[^}]*\\}/", "")) :
    "{${match[0]}} of integrations[\"${route.integration}\"] on ${key}" if !contains(local.path_parameters[key], match[0])
  ]]))

  # What the answers in the cache are kept by: the path, what the route says and, on a route that is not public nor
  # shared, who asks.
  cache_keys = { for key, route in local.all_routes : key => route.cache == null ? [] : distinct(concat(
    [for name in local.path_parameters[key] : "method.request.path.${name}"],
    [for source in route.cache.key_parameters : "method.request.${trimprefix(source, "$request.")}"],
    route.authorization == null || route.cache.shared ? [] : try(
      [for source in var.authorizers[route.authorization].lambda.identity_sources : "method.request.${trimprefix(source, "$request.")}" if startswith(source, "$request.")],
      ["method.request.${trimprefix(var.authorizers[route.authorization].jwt.identity_source, "$request.")}"],
      ["method.request.header.Authorization"],
    ),
  )) }

  # A parameter only reaches a mapping or the key of the cache when the operation declares it.
  cited_parameters = { for key, route in local.all_routes : key => distinct(concat(
    [for name in local.path_parameters[key] : "path.${name}"],
    [for value in values(local.request_mappings[key]) : trimprefix(value, "method.request.") if can(regex("^method\\.request\\.(header|querystring)\\.", value))],
    [for value in local.cache_keys[key] : trimprefix(value, "method.request.")],
  )) }

  operations = { for key, route in local.all_routes : key => { for field, value in {
    responses = merge(
      { for code in ["200", "400", "502"] : code => {
        description = code
        headers     = { for name in keys(local.answer_headers) : name => { schema = { type = "string" } } }
      } if var.integrations[route.integration].service != null },
      { for mock in var.integrations[route.integration].mock[*] : tostring(mock.status_code) => {
        description = "Fixed answer"
        headers     = { for name in concat(keys(local.answer_headers), keys(mock.headers)) : name => { schema = { type = "string" } } }
      } },
    )
    parameters = [for cited in local.cited_parameters[key] : {
      name     = join(".", slice(split(".", cited), 1, length(split(".", cited))))
      in       = split(".", cited)[0] == "querystring" ? "query" : split(".", cited)[0]
      required = startswith(cited, "path.")
      schema   = { type = "string" }
    }]
    security = concat(
      [for scheme in route.authorization[*] : { (scheme) = route.scopes }],
      [for scheme in ["api_key"] : { (scheme) = [] } if route.api_key_required],
    )
    "x-amazon-apigateway-auth" = { type = "NONE" }
    "x-amazon-apigateway-integration" = merge(
      { httpMethod = route.method, passthroughBehavior = "when_no_match", timeoutInMillis = floor(var.integrations[route.integration].timeout_in_seconds * 1000 + 0.5) },
      local.destinations[route.integration],
      { for name in ["uri"] : name => "${local.destinations[route.integration].uri}${local.balancer_paths[key]}" if var.integrations[route.integration].load_balancer != null },
      # A claim of a token of jwt comes as JSON, and every other value as plain text.
      { for name in ["requestTemplates"] : name => {
        for type in var.integrations[route.integration].service.content_types : type => local.service_templates[route.integration][try(var.authorizers[route.authorization].jwt, null) == null ? "other" : "jwt"]
      } if contains(keys(local.service_templates), route.integration) },
      { for name in ["requestParameters"] : name => local.request_mappings[key] if length(local.request_mappings[key]) > 0 },
      { for name in ["responseTransferMode"] : name => "STREAM" if var.integrations[route.integration].response_streaming },
      { for name in ["cacheKeyParameters"] : name => local.cache_keys[key] if route.cache != null },
    )
  } : field => value if field != "x-amazon-apigateway-auth" || route.authorization == null } }

  # The preflight of a browser, and the headers that answers of the API itself carry to a page of another origin.
  # With "*" in the list, the others add nothing: every origin is let in.
  cors_origins = var.cors == null ? [] : contains(var.cors.allow_origins, "*") ? ["*"] : var.cors.allow_origins

  cors_headers = var.cors == null ? {} : { for name, value in {
    "Access-Control-Allow-Origin"      = local.cors_origins[0]
    "Access-Control-Allow-Methods"     = join(",", var.cors.allow_methods)
    "Access-Control-Allow-Headers"     = join(",", var.cors.allow_headers)
    "Access-Control-Max-Age"           = try(tostring(var.cors.max_age_in_seconds), "")
    "Access-Control-Allow-Credentials" = var.cors.allow_credentials ? "true" : ""
    "Vary"                             = length(local.cors_origins) > 1 ? "Origin" : ""
  } : name => value if value != null && value != "" }

  # One origin is written as it is. Of several, the template takes the one of the page. A text may come right after, so
  # each directive ends between braces: #endup would be no directive at all.
  echo_origin = length(local.cors_origins) < 2 ? "" : join("", concat(
    # A browser sends Origin, or origin over HTTP/2, and a template tells one from the other.
    ["#set($origin = $input.params().header.get('Origin'))#if(!$origin || $origin == '')#set($origin = $input.params().header.get('origin'))#{end}"],
    [for origin in local.cors_origins : "#if($origin == '${origin}')#set($context.responseOverride.header.Access-Control-Allow-Origin = $origin)#{end}"],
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

  # The errors that the document of a contract changes by itself.
  document_responses = try(merge(local.document["x-amazon-apigateway-gateway-responses"], {}), {})

  # The errors that API Gateway answers by itself also reach the page. AWS takes no condition there, so with several
  # origins an error echoes whichever asked. What the call writes, cors included, wins over the document, field by field,
  # and the headers of cors are on every error that either one changes, which would otherwise have none.
  gateway_responses = { for type in distinct(concat(var.cors == null ? [] : ["DEFAULT_4XX", "DEFAULT_5XX"], keys(var.gateway_responses), keys(local.document_responses))) : type => merge(
    { for name in ["responseTemplates"] : name => { "application/json" = "{\"message\":$context.error.messageString}" } if !contains(keys(local.document_responses), type) },
    try(merge(local.document_responses[type], {}), {}),
    { for name in ["statusCode"] : name => tostring(var.gateway_responses[type].status_code) if try(var.gateway_responses[type].status_code, null) != null },
    { for name in ["responseTemplates"] : name => merge(try(local.document_responses[type].responseTemplates, {}), { "application/json" = var.gateway_responses[type].body }) if try(var.gateway_responses[type].body, null) != null },
    { responseParameters = merge(
      try(merge(local.document_responses[type].responseParameters, {}), {}),
      { for header, value in local.answer_headers : "gatewayresponse.header.${header}" =>
      header == "Access-Control-Allow-Origin" && length(local.cors_origins) > 1 ? "method.request.header.origin" : "'${value}'" },
      { for header, value in try(var.gateway_responses[type].headers, {}) : "gatewayresponse.header.${header}" => "'${value}'" },
    ) },
  ) }

  # The document.
  security_schemes = merge(
    {
      iam     = { type = "apiKey", name = "Authorization", in = "header", "x-amazon-apigateway-authtype" = "awsSigv4" }
      api_key = { type = "apiKey", name = "x-api-key", in = "header" }
    },
    { for key, authorizer in var.authorizers : key => merge(
      {
        type = "apiKey"
        in   = "header"
        name = (
          authorizer.jwt != null ? trimprefix(authorizer.jwt.identity_source, "$request.header.") :
          authorizer.lambda != null ? (length(authorizer.lambda.identity_sources) == 1 && startswith(authorizer.lambda.identity_sources[0], "$request.header.") ? trimprefix(authorizer.lambda.identity_sources[0], "$request.header.") : "Unused") :
          "Authorization"
        )
        "x-amazon-apigateway-authtype" = authorizer.jwt != null ? "jwt" : authorizer.lambda != null ? "custom" : "cognito_user_pools"
      },
      { "x-amazon-apigateway-authorizer" = jsondecode(
        authorizer.jwt != null ? jsonencode({
          type = "jwt"
          jwtConfiguration = {
            issuers = [for own in concat([{ issuer = authorizer.jwt.issuer, audience = authorizer.jwt.audience, claims = authorizer.jwt.claims }], authorizer.jwt.other_issuers) : {
              issuer           = own.issuer
              audiences        = own.audience
              additionalClaims = [for claim, value in own.claims : { claimName = claim, format = "SINGLE_STRING", required = true, expectedValues = [value] }]
            }]
            defaultAlgorithms = authorizer.jwt.algorithms
          }
        }) :
        authorizer.lambda != null ? jsonencode({
          type          = authorizer.lambda.type
          authorizerUri = "arn:${local.partition}:apigateway:${local.region}:lambda:path/2015-03-31/functions/${authorizer.lambda.arn}/invocations"
          identitySource = join(", ", concat(
            [for source in authorizer.lambda.identity_sources : startswith(source, "$request.") ? "method.request.${trimprefix(source, "$request.")}" : trimprefix(source, "$")],
            authorizer.lambda.cache_ttl_in_seconds > 0 && authorizer.lambda.type == "request" ? ["context.httpMethod", "context.resourcePath"] : [],
          ))
          authorizerResultTtlInSeconds = authorizer.lambda.cache_ttl_in_seconds
        }) :
        jsonencode({ type = "cognito_user_pools", providerARNs = authorizer.cognito.user_pool_arns })
      ) },
    ) },
  )

  # A whole document keeps what it says, and takes from the module what it lacks.
  whole_paths = { for path, item in try(merge(local.document.paths, {}), {}) : path => merge(
    local.preflight,
    { for field, value in item : field => value if !contains(concat(local.http_methods, ["x-amazon-apigateway-any-method"]), field) },
    { for field, operation in item : field => merge(
      { for name in ["x-amazon-apigateway-auth"] : name => { type = "NONE" } if try(local.contract_routes["${field == "x-amazon-apigateway-any-method" ? "ANY" : upper(field)} ${path}"].authorization == null, false) },
      try(local.operations["${field == "x-amazon-apigateway-any-method" ? "ANY" : upper(field)} ${path}"], {}),
      operation,
      {
        security = concat(
          local.contract_operations["${field == "x-amazon-apigateway-any-method" ? "ANY" : upper(field)} ${path}"].security,
          [for scheme in ["api_key"] : { (scheme) = [] } if local.contract_operations["${field == "x-amazon-apigateway-any-method" ? "ANY" : upper(field)} ${path}"].settings.api_key_required],
        )
        # AWS refuses the same parameter twice.
        parameters = concat(
          try(operation.parameters, []),
          [for parameter in try(local.operations["${field == "x-amazon-apigateway-any-method" ? "ANY" : upper(field)} ${path}"].parameters, []) : parameter
            if !contains([for own in concat(try(operation.parameters, []), try(item.parameters, [])) :
          try(own.name, local.document.components.parameters[trimprefix(own["$ref"], "#/components/parameters/")].name, "")], parameter.name)],
        )
      },
      # The integration of a service or of a fixed answer names codes and headers that the operation has to declare.
      # They add to the ones of the document, which win, and whose $ref is written out to take a header more.
      { for name in ["responses"] : name => merge(
        try({ for code, own in operation.responses : code => own }, {}),
        { for code, added in local.operations["${field == "x-amazon-apigateway-any-method" ? "ANY" : upper(field)} ${path}"].responses : code => merge(
          added,
          try(local.document.components.responses[trimprefix(operation.responses[code]["$ref"], "#/components/responses/")], operation.responses[code], {}),
          { headers = merge(added.headers, try(local.document.components.responses[trimprefix(operation.responses[code]["$ref"], "#/components/responses/")].headers, operation.responses[code].headers, {})) },
        ) },
      ) if try(length(local.operations["${field == "x-amazon-apigateway-any-method" ? "ANY" : upper(field)} ${path}"].responses), 0) > 0 },
    ) if contains(concat(local.http_methods, ["x-amazon-apigateway-any-method"]), field) },
  ) if startswith(path, "/") }

  # The private API only answers through its endpoints, unless the caller writes another policy.
  policy = var.policy != null ? jsondecode(var.policy.json) : jsondecode(var.private == null ? "null" : jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = "*"
      Action    = "execute-api:Invoke"
      Resource  = "execute-api:/*"
      Condition = { StringEquals = { "aws:SourceVpce" = try(var.private.vpc_endpoint_ids, []) } }
    }]
  }))

  validators = {
    all        = { validateRequestBody = true, validateRequestParameters = true }
    body       = { validateRequestBody = true, validateRequestParameters = false }
    parameters = { validateRequestBody = false, validateRequestParameters = true }
  }

  body = jsonencode(merge(
    # A security at the root would only make the import warn: each operation has its copy.
    { for field, value in try(merge(local.document, {}), {}) : field => value if local.whole && field != "security" },
    {
      openapi = local.whole ? try(local.document.openapi, "3.0.1") : "3.0.1"
      info    = merge({ title = var.name, version = try(tostring(local.document.info.version), "1.0") }, { for name in ["description"] : name => var.description if var.description != "" })
      servers = [{
        url = "/"
        "x-amazon-apigateway-endpoint-configuration" = merge(
          { disableExecuteApiEndpoint = local.closed_endpoint },
          { for name in ["vpcEndpointIds"] : name => var.private.vpc_endpoint_ids if var.private != null },
        )
      }]
      # A declared OPTIONS takes the place of the preflight.
      paths = { for path, item in merge(
        { for path in distinct([for route in local.all_routes : route.path]) : path => merge(
          local.preflight,
          { for key, route in local.all_routes : (route.method == "ANY" ? "x-amazon-apigateway-any-method" : lower(route.method)) => local.operations[key] if route.path == path },
        ) if !local.whole },
        { for path, item in local.whole_paths : path => item if local.whole },
      ) : path => item }
      components = merge(
        { for name, value in try(merge(local.document.components, {}), {}) : name => value if local.whole },
        { securitySchemes = merge({ for name, value in try(merge(local.document.components.securitySchemes, {}), {}) : name => value if local.whole }, local.security_schemes) },
      )
      "x-amazon-apigateway-api-key-source"       = "HEADER"
      "x-amazon-apigateway-security-policy"      = local.security_policy
      "x-amazon-apigateway-endpoint-access-mode" = "BASIC"
      "x-amazon-apigateway-gateway-responses"    = local.gateway_responses
    },
    { for name in ["x-amazon-apigateway-policy"] : name => local.policy if var.policy != null || var.private != null },
    { for name in ["x-amazon-apigateway-binary-media-types"] : name => var.binary_media_types if length(var.binary_media_types) > 0 },
    { for name in ["x-amazon-apigateway-minimum-compression-size"] : name => var.minimum_compression_size_in_bytes if var.minimum_compression_size_in_bytes != null },
    { for name in ["x-amazon-apigateway-request-validators"] : name => merge(local.validators, try(merge(local.document["x-amazon-apigateway-request-validators"], {}), {})) if try(var.contract.validation, null) != null },
    { for name in ["x-amazon-apigateway-request-validator"] : name => var.contract.validation if try(var.contract.validation, null) != null },
  ))
}

# The whole document each time: what an import does not carry goes back to the default of AWS, and the provider
# applies nothing again after it.
resource "aws_api_gateway_rest_api_put" "this" {
  rest_api_id      = aws_api_gateway_rest_api.this.id
  body             = local.body
  fail_on_warnings = var.contract == null ? true : var.contract.fail_on_warnings

  # Here and not in a validation: only here is $default already opened in the paths it takes.
  lifecycle {
    precondition {
      condition     = length(local.unfilled_braces) == 0
      error_message = "integrations[*].http.url and integrations[*].request_parameters[\"overwrite:path\"] fill a name in braces with the parameter of that name in the path of the route, and these have none: ${join("; ", local.unfilled_braces)}. $default is opened as ANY on each path, ANY / included, which has no parameter."
    }
  }
}
