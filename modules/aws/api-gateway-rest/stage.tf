locals {
  # Neither the path, the query string nor what a token says: they may carry personal data.
  log_format = jsonencode({
    requestId               = "$context.requestId"
    sourceIp                = "$context.identity.sourceIp"
    requestTime             = "$context.requestTime"
    httpMethod              = "$context.httpMethod"
    routeKey                = "$context.httpMethod $context.resourcePath"
    status                  = "$context.status"
    responseLength          = "$context.responseLength"
    responseLatency         = "$context.responseLatency"
    integrationLatency      = "$context.integrationLatency"
    integrationErrorMessage = "$context.integrationErrorMessage"
    authorizerError         = "$context.authorizer.error"
    wafResponseCode         = "$context.wafResponseCode"
    wafError                = "$context.waf.error"
  })

  # The routes with a limit or a cache of their own, by METHOD /path or by operationId.
  own_settings = merge(
    { for key, route in var.routes : key => { throttling = route.throttling, cache = route.cache } if route.throttling != null || route.cache != null },
    var.contract == null ? {} : { for key, operation in var.contract.operations : key => { throttling = operation.throttling, cache = operation.cache } if operation.throttling != null || operation.cache != null },
  )

  # AWS takes no ANY here, so it is opened in every method. A method that the path declares is its own route, and
  # takes nothing from ANY. The keys come from the call only, and never from the document, which may be unknown.
  declared_routes = concat(keys(var.routes), keys(local.contract_operations))
  method_settings = merge(
    merge([for key, settings in local.own_settings : {
      for method in local.http_methods : "${upper(method)} ${trimprefix(key, "ANY ")}" =>
      contains(local.declared_routes, "${upper(method)} ${trimprefix(key, "ANY ")}") ? { throttling = null, cache = null } : settings
    } if startswith(key, "ANY ")]...),
    { for key, settings in local.own_settings : key => settings if !startswith(key, "ANY ") },
  )

  # An operationId is only a path once the document is read. A document may repeat one, and contract.operations then
  # takes none of them by it, so the list only has one.
  operation_paths = { for key, operation in local.contract_operations : operation.operation_id => key... if operation.operation_id != null }
}

resource "aws_cloudwatch_log_group" "access" {
  count = var.access_logs.enabled ? 1 : 0

  name              = "/aws/apigateway/${var.name}"
  retention_in_days = var.access_logs.retention_in_days
  kms_key_id        = var.access_logs.kms_key_arn
  tags              = var.tags
}

# The name is AWS's own. Created here so that it has a retention.
resource "aws_cloudwatch_log_group" "execution" {
  count = var.execution_logs.level == "OFF" ? 0 : 1

  name              = "API-Gateway-Execution-Logs_${aws_api_gateway_rest_api.this.id}/${var.stage_name}"
  retention_in_days = var.access_logs.retention_in_days
  kms_key_id        = var.access_logs.kms_key_arn
  tags              = var.tags
}

resource "aws_api_gateway_stage" "this" {
  rest_api_id   = aws_api_gateway_rest_api.this.id
  deployment_id = aws_api_gateway_deployment.this.id
  stage_name    = var.stage_name

  variables = merge(
    var.stage_variables,
    { for key, integration in var.integrations : local.stage_variable[key] => join(":", slice(split(":", integration.lambda.arn), 6, length(split(":", integration.lambda.arn)))) if integration.lambda == null ? false : integration.lambda.permission },
    { for name in ["vpc_link_id"] : name => local.vpc_link_id if var.vpc_link != null || var.vpc_link_id != null },
  )

  cache_cluster_enabled = var.cache != null
  cache_cluster_size    = var.cache == null ? null : tostring(var.cache.size_in_gb)
  xray_tracing_enabled  = var.xray_tracing

  dynamic "access_log_settings" {
    for_each = aws_cloudwatch_log_group.access

    content {
      destination_arn = access_log_settings.value.arn
      format          = var.access_logs.format == null ? local.log_format : var.access_logs.format
    }
  }

  tags = var.tags

  # No route goes live before its function accepts the requests of the API.
  depends_on = [
    aws_cloudwatch_log_group.execution,
    aws_lambda_permission.authorizer,
    aws_lambda_permission.integration,
    aws_vpc_security_group_egress_rule.vpc_link,
    aws_vpc_security_group_ingress_rule.load_balancer,
  ]

  # Whatever the stage uses only goes after the stage has left it. AWS deletes no stage that a domain is
  # mapped to, so under a new name the new stage also comes first.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_api_gateway_method_settings" "default" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  stage_name  = aws_api_gateway_stage.this.stage_name
  method_path = "*/*"

  settings {
    throttling_rate_limit  = var.throttling.rate_limit
    throttling_burst_limit = var.throttling.burst_limit
    metrics_enabled        = var.detailed_metrics
    logging_level          = var.execution_logs.level
    data_trace_enabled     = var.execution_logs.write_bodies
    caching_enabled        = false
  }

  # A renamed stage takes its limit before the old one loses it, which the domain still leads to.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_wafv2_web_acl_association" "this" {
  count = var.web_acl == null ? 0 : 1

  resource_arn = aws_api_gateway_stage.this.arn
  web_acl_arn  = var.web_acl.arn
}

resource "aws_api_gateway_method_settings" "route" {
  for_each = local.method_settings

  rest_api_id = aws_api_gateway_rest_api.this.id
  stage_name  = aws_api_gateway_stage.this.stage_name
  # A slash of the path is written ~1.
  method_path = format("%s/%s",
    replace(split(" ", try(local.operation_paths[each.key][0], each.key))[1], "/", "~1"),
    split(" ", try(local.operation_paths[each.key][0], each.key))[0],
  )

  # A method takes nothing from the settings of the stage, so it repeats them.
  settings {
    throttling_rate_limit                      = each.value.throttling == null ? var.throttling.rate_limit : each.value.throttling.rate_limit
    throttling_burst_limit                     = each.value.throttling == null ? var.throttling.burst_limit : each.value.throttling.burst_limit
    metrics_enabled                            = var.detailed_metrics
    logging_level                              = var.execution_logs.level
    data_trace_enabled                         = var.execution_logs.write_bodies
    caching_enabled                            = each.value.cache != null
    cache_ttl_in_seconds                       = each.value.cache == null ? null : each.value.cache.ttl_in_seconds
    cache_data_encrypted                       = each.value.cache != null
    require_authorization_for_cache_control    = true
    unauthorized_cache_control_header_strategy = "SUCCEED_WITH_RESPONSE_HEADER"
  }

  depends_on = [aws_api_gateway_method_settings.default]
}
