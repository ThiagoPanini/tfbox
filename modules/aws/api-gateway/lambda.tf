locals {
  # Integrations whose function may go on after the API has given up on the answer.
  slow_integrations = [
    for key, integration in var.integrations : key
    if try(integration.lambda.timeout > integration.timeout_in_seconds, false)
  ]

  # The API waits 10 seconds for the function of an authorizer, and no option changes it.
  slow_authorizers = [
    for key, authorizer in var.authorizers : key
    if try(authorizer.lambda.timeout > 10, false)
  ]
}

# One for each named integration and not for each route: a function takes about 20 KB of policy.
resource "aws_lambda_permission" "integration" {
  # Level by level: try() over an unknown attribute would make the whole filter unknown.
  for_each = { for key, integration in var.integrations : key => integration.lambda if integration.lambda == null ? false : integration.lambda.permission }

  statement_id = "${var.name}-${aws_apigatewayv2_api.this.id}-integration-${each.key}"
  action       = "lambda:InvokeFunction"
  principal    = "apigateway.amazonaws.com"
  source_arn   = "${aws_apigatewayv2_api.this.execution_arn}/*/*"

  # Given the ARN with the version or the alias, the provider would replace the permission in every apply.
  function_name = join(":", slice(split(":", each.value.arn), 0, 7))
  qualifier     = try(split(":", each.value.arn)[7], null)
}

# Of a function that authorizes: the API may invoke it only as that authorizer.
resource "aws_lambda_permission" "authorizer" {
  for_each = { for key, authorizer in var.authorizers : key => authorizer.lambda if authorizer.lambda == null ? false : authorizer.lambda.permission }

  statement_id = "${var.name}-${aws_apigatewayv2_api.this.id}-authorizer-${each.key}"
  action       = "lambda:InvokeFunction"
  principal    = "apigateway.amazonaws.com"
  source_arn   = "${aws_apigatewayv2_api.this.execution_arn}/authorizers/${aws_apigatewayv2_authorizer.this[each.key].id}"

  function_name = join(":", slice(split(":", each.value.arn), 0, 7))
  qualifier     = try(split(":", each.value.arn)[7], null)
}

# Warnings and not errors: the same function may also serve something that waits longer, such as a queue.
check "function_timeout" {
  assert {
    condition     = length(local.slow_integrations) == 0
    error_message = "The function may run longer than the API waits for its answer in these integrations: ${join(", ", local.slow_integrations)}. The caller then gets an error while the function goes on. Lower the timeout of the function to what the API waits, or raise timeout_in_seconds of the integration, which goes up to 30."
  }
}

check "authorizer_timeout" {
  assert {
    condition     = length(local.slow_authorizers) == 0
    error_message = "The function may run longer than the 10 seconds the API waits for it in these authorizers: ${join(", ", local.slow_authorizers)}. The caller then gets an error while the function goes on. Lower the timeout of the function to 10 seconds or less."
  }
}
