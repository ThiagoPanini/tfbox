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
}

resource "aws_api_gateway_stage" "this" {
  rest_api_id   = aws_api_gateway_rest_api.this.id
  deployment_id = aws_api_gateway_deployment.this.id
  stage_name    = var.stage_name

  variables = merge(
    var.stage_variables,
    { for key, integration in var.integrations : local.stage_variable[key] => join(":", slice(split(":", integration.lambda.arn), 6, length(split(":", integration.lambda.arn)))) if integration.lambda == null ? false : integration.lambda.permission },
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
    aws_lambda_permission.integration,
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
}
