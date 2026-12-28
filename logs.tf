# The log of a web ACL only goes to a log group whose name starts with aws-waf-logs-.
resource "aws_cloudwatch_log_group" "this" {
  count = var.logs.enabled ? 1 : 0

  region            = local.region
  name              = "aws-waf-logs-${var.name}"
  retention_in_days = var.logs.retention_in_days
  kms_key_id        = var.logs.kms_key_arn
  tags              = var.tags
}

resource "aws_wafv2_web_acl_logging_configuration" "this" {
  count = var.logs.enabled ? 1 : 0

  region                  = local.region
  resource_arn            = aws_wafv2_web_acl.this.arn
  log_destination_configs = [aws_cloudwatch_log_group.this[0].arn]

  # A single filter: the provider keeps filters in no order, and AWS reads them in order
  # (https://github.com/hashicorp/terraform-provider-aws/issues/32665).
  dynamic "logging_filter" {
    for_each = var.logs.all_requests ? [] : [1]

    content {
      default_behavior = "DROP"

      filter {
        behavior    = "KEEP"
        requirement = "MEETS_ANY"

        dynamic "condition" {
          for_each = ["BLOCK", "CAPTCHA", "CHALLENGE", "COUNT"]

          content {
            action_condition {
              action = condition.value
            }
          }
        }
      }
    }
  }
}
