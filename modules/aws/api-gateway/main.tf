/**
 * Creates an HTTP API of API Gateway whose routes call Lambda functions, with a limit of
 * requests and access logs. Every route says who may call it, and there is no default:
 * `public` lets anyone in, and `iam` only requests signed by who is allowed
 * `execute-api:Invoke` on the route. A route without `authorization` stops the `plan`.
 *
 * The functions and their roles come from outside. `integrations` names each destination,
 * and `routes` says which one each route calls. The whole `lambda-function` module fits
 * in the `lambda` of an integration, and the module lets the API invoke the function. The
 * `url` output depends on no route and on no function, so a function may receive it in its
 * environment:
 *
 * ```hcl
 * module "orders" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/lambda-function/vX.Y.Z"
 *
 *   name       = "orders"
 *   source_dir = "${path.module}/src"
 *   runtime    = "python3.14"
 *   handler    = "main.handler"
 *   role_arn   = var.role_arn
 *
 *   environment_variables = { API_URL = module.api.url }
 * }
 *
 * module "api" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/api-gateway/vX.Y.Z"
 *
 *   name         = "shop"
 *   integrations = { orders = { lambda = module.orders } }
 *
 *   routes = {
 *     "GET /orders"  = { integration = "orders", authorization = "iam" }
 *     "GET /health"  = { integration = "orders", authorization = "public" }
 *     "POST /orders" = { integration = "orders", authorization = "iam", throttling = { rate_limit = 10, burst_limit = 20 } }
 *   }
 * }
 * ```
 *
 * The API has a single stage, `$default`, which publishes every change on its own, so its
 * address has no stage in it. For another environment, call the module again with another
 * `name`: the log groups are named after the API, so two with the same name would collide.
 *
 * Without `throttling`, each route takes 1,000 requests a second, with bursts of 500. It is
 * the limit of each route, not of the whole API.
 *
 * Access logs are on and kept for 30 days. With them, whoever applies also needs the
 * permissions of the log delivery of CloudWatch, such as `logs:CreateLogDelivery`,
 * `logs:PutResourcePolicy` and `logs:DescribeResourcePolicies`. AWS may refuse the stage
 * right after the API is created, with `Cannot find log delivery`: apply again. Turning
 * the logs on or off recreates the stage, and the API is offline for a moment.
 *
 * Each integration of a function has one permission, for every route of the API. For a
 * function of another account, set `permission = false`, and its owner writes it, with the
 * `execution_arn` output. The API waits for the answer of a function for at most 30
 * seconds, and `plan` warns about a function that may run longer.
 *
 * It is an HTTP API, not a REST one: it takes no AWS WAF, no API key and no quota by client.
 */

# Reads no variable that carries the ARN of a neighbour, so that a function may receive the URL of
# the API in its environment without a cycle.
resource "aws_apigatewayv2_api" "this" {
  name                         = var.name
  description                  = var.description
  protocol_type                = "HTTP"
  ip_address_type              = var.ip_address_type
  disable_execute_api_endpoint = !coalesce(var.execute_api_endpoint, true)

  tags = var.tags
}

# One integration of AWS for each route, copied from the named one. AWS refuses to delete an
# integration that a route still uses, so one shared by the routes would not survive a rename.
resource "aws_apigatewayv2_integration" "this" {
  for_each = var.routes

  api_id                 = aws_apigatewayv2_api.this.id
  integration_type       = "AWS_PROXY"
  integration_method     = "POST"
  integration_uri        = var.integrations[each.value.integration].lambda.arn
  payload_format_version = var.integrations[each.value.integration].lambda.payload_format_version
  # Seconds times 1000 is not always a whole number for Terraform, and the provider takes nothing else.
  timeout_milliseconds = floor(var.integrations[each.value.integration].timeout_in_seconds * 1000 + 0.5)

  # No route goes live before its function accepts the requests of the API.
  depends_on = [aws_lambda_permission.integration]
}

resource "aws_apigatewayv2_route" "this" {
  for_each = var.routes

  api_id    = aws_apigatewayv2_api.this.id
  route_key = each.key
  target    = "integrations/${aws_apigatewayv2_integration.this[each.key].id}"
  # Only a route that says public is open.
  authorization_type = each.value.authorization == "public" ? "NONE" : "AWS_IAM"
}
