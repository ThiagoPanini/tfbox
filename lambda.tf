locals {
  # Integrations whose function may go on after the API has given up on the answer.
  slow_integrations = [
    for key, integration in var.integrations : key
    if try(integration.lambda.timeout > integration.timeout_in_seconds, false)
  ]
}

resource "aws_lambda_permission" "integration" {
  for_each = { for key, integration in var.integrations : key => integration.lambda if integration.lambda == null ? false : integration.lambda.permission }

  statement_id  = "${var.name}-${aws_api_gateway_rest_api.this.id}-integration-${each.key}"
  action        = "lambda:InvokeFunction"
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.this.execution_arn}/*/*"
  function_name = join(":", slice(split(":", each.value.arn), 0, 7))
  qualifier     = try(split(":", each.value.arn)[7], null)

  # The stage variable names the function by its name only, so one of elsewhere would reach a function of the same
  # name here. The account of a new API is only known at the apply.
  lifecycle {
    precondition {
      condition     = split(":", each.value.arn)[3] == local.region && split(":", each.value.arn)[4] == local.account_id
      error_message = "integrations[\"${each.key}\"].lambda is a function of another account or region than the API: set permission = false, and have its owner let the API invoke it, with \"<execution_arn>/*/*\" as source_arn."
    }
  }
}

# The import gives no ID of an authorizer, so the permission is for any authorizer of this API.
resource "aws_lambda_permission" "authorizer" {
  for_each = { for key, authorizer in var.authorizers : key => authorizer.lambda if authorizer.lambda == null ? false : authorizer.lambda.permission }

  statement_id  = "${var.name}-${aws_api_gateway_rest_api.this.id}-authorizer-${each.key}"
  action        = "lambda:InvokeFunction"
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.this.execution_arn}/authorizers/*"
  function_name = join(":", slice(split(":", each.value.arn), 0, 7))
  qualifier     = try(split(":", each.value.arn)[7], null)

  # AWS adds a permission only to a function of the account and region of who asks. The account of a new API is only
  # known at the apply.
  lifecycle {
    precondition {
      condition     = split(":", each.value.arn)[3] == local.region && split(":", each.value.arn)[4] == local.account_id
      error_message = "authorizers[\"${each.key}\"].lambda is a function of another account or region than the API: set permission = false, and have its owner let the API invoke it, with \"<execution_arn>/authorizers/*\" as source_arn."
    }
  }
}

# A warning and not an error: the same function may also serve something that waits longer, such as a queue.
check "function_timeout" {
  assert {
    condition     = length(local.slow_integrations) == 0
    error_message = "The function may run longer than the API waits for its answer in these integrations: ${join(", ", local.slow_integrations)}. The caller then gets an error while the function goes on. Lower the timeout of the function to what the API waits, or raise timeout_in_seconds of the integration, which above 29 takes a higher quota of AWS."
  }
}
