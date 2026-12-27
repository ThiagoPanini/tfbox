locals {
  # Neither the path, the query string nor the claims of the token, which may carry personal data.
  log_format = jsonencode({
    requestId               = "$context.requestId"
    sourceIp                = "$context.identity.sourceIp"
    requestTime             = "$context.requestTime"
    httpMethod              = "$context.httpMethod"
    routeKey                = "$context.routeKey"
    status                  = "$context.status"
    responseLength          = "$context.responseLength"
    responseLatency         = "$context.responseLatency"
    integrationLatency      = "$context.integrationLatency"
    integrationErrorMessage = "$context.integrationErrorMessage"
    authorizerError         = "$context.authorizer.error"
  })
}

resource "aws_cloudwatch_log_group" "this" {
  count = var.access_logs.enabled ? 1 : 0

  name              = "/aws/apigateway/${var.name}"
  retention_in_days = var.access_logs.retention_in_days
  kms_key_id        = var.access_logs.kms_key_arn

  tags = var.tags
}

# The provider cannot turn the access logs of a stage off: it keeps them on in AWS, and plans the same
# change forever (https://github.com/hashicorp/terraform-provider-aws/issues/51990). So the stage is
# recreated, in both directions.
resource "terraform_data" "access_logs" {
  input = var.access_logs.enabled
}

resource "aws_apigatewayv2_stage" "this" {
  api_id      = aws_apigatewayv2_api.this.id
  name        = "$default"
  auto_deploy = true

  # Always with both numbers: the provider sends zero for a missing one, and the API answers 429 to every request.
  default_route_settings {
    throttling_rate_limit    = var.throttling.rate_limit
    throttling_burst_limit   = var.throttling.burst_limit
    detailed_metrics_enabled = var.detailed_metrics
  }

  dynamic "route_settings" {
    for_each = { for key, route in local.routes : key => route.throttling if route.throttling != null }

    content {
      route_key              = route_settings.key
      throttling_rate_limit  = route_settings.value.rate_limit
      throttling_burst_limit = route_settings.value.burst_limit
      # The settings of a route take nothing from the default ones.
      detailed_metrics_enabled = var.detailed_metrics
    }
  }

  dynamic "access_log_settings" {
    for_each = aws_cloudwatch_log_group.this

    content {
      destination_arn = access_log_settings.value.arn
      format          = var.access_logs.format == null ? local.log_format : var.access_logs.format
    }
  }

  tags = var.tags

  # AWS only takes the settings of a route that exists.
  depends_on = [aws_apigatewayv2_route.this]

  lifecycle {
    replace_triggered_by = [terraform_data.access_logs]
  }
}
