resource "aws_lambda_permission" "integration" {
  for_each = { for key, integration in var.integrations : key => integration.lambda if integration.lambda == null ? false : integration.lambda.permission }

  statement_id  = "${var.name}-${aws_api_gateway_rest_api.this.id}-integration-${each.key}"
  action        = "lambda:InvokeFunction"
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_api_gateway_rest_api.this.execution_arn}/*/*"
  function_name = join(":", slice(split(":", each.value.arn), 0, 7))
  qualifier     = try(split(":", each.value.arn)[7], null)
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
}
