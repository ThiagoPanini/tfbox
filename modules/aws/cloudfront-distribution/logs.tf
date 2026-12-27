locals {
  # What identifies a request without the query string and the cookies, which carry tokens. The Referer is left out
  # too: it carries the query string of the page before.
  log_fields = [
    "timestamp(ms)", "c-ip", "c-country", "cs-method", "x-host-header", "cs-uri-stem", "cache-behavior-path-pattern",
    "sc-status", "sc-bytes", "cs-bytes", "time-taken", "x-edge-location", "x-edge-result-type",
    "x-edge-detailed-result-type", "x-edge-request-id", "cs-protocol", "ssl-protocol", "cs(User-Agent)",
  ]
}

# CloudFront only delivers its logs through us-east-1.
resource "aws_cloudwatch_log_group" "access" {
  count = var.access_logs.enabled ? 1 : 0

  region            = "us-east-1"
  name              = "/aws/cloudfront/${var.name}"
  retention_in_days = var.access_logs.retention_in_days
  kms_key_id        = var.access_logs.kms_key_arn
  tags              = var.tags
}

resource "aws_cloudwatch_log_delivery_source" "access" {
  count = var.access_logs.enabled ? 1 : 0

  region       = "us-east-1"
  name         = "${var.name}-access-logs"
  log_type     = "ACCESS_LOGS"
  resource_arn = aws_cloudfront_distribution.this.arn
  tags         = var.tags
}

resource "aws_cloudwatch_log_delivery_destination" "access" {
  count = var.access_logs.enabled ? 1 : 0

  region        = "us-east-1"
  name          = "${var.name}-access-logs"
  output_format = "json"
  tags          = var.tags

  delivery_destination_configuration {
    destination_resource_arn = aws_cloudwatch_log_group.access[0].arn
  }
}

resource "aws_cloudwatch_log_delivery" "access" {
  count = var.access_logs.enabled ? 1 : 0

  region                   = "us-east-1"
  delivery_source_name     = aws_cloudwatch_log_delivery_source.access[0].name
  delivery_destination_arn = aws_cloudwatch_log_delivery_destination.access[0].arn
  record_fields            = coalesce(var.access_logs.fields, local.log_fields)
  tags                     = var.tags
}
