/**
 * Creates an HTTP API of API Gateway whose routes call Lambda functions, with a limit of
 * requests and access logs. Every route says who may call it, and the module has no default:
 * `public` lets anyone in, `iam` only requests signed by who is allowed
 * `execute-api:Invoke` on the route, and the name of an authorizer asks it. A route without
 * `authorization` stops the `plan`.
 *
 * The functions and their roles come from outside. `integrations` names each destination,
 * and `routes`, or a `contract`, says which one each route calls. The whole `lambda-function` module fits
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
 * A token of a common login needs no function: a `jwt` authorizer takes the issuer and the
 * audience, and a route may require scopes of the token. For another kind of check, write a
 * function and name it in a `lambda` authorizer. The module creates none, because its code is
 * yours, and the `lambda-function` module may create it in the same configuration:
 *
 * ```hcl
 * module "authorizer" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/lambda-function/vX.Y.Z"
 *
 *   name       = "shop-authorizer"
 *   source_dir = "${path.module}/authorizer"
 *   runtime    = "python3.14"
 *   handler    = "main.handler"
 *   role_arn   = var.role_arn
 *   timeout    = 5
 * }
 *
 * module "api" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/api-gateway/vX.Y.Z"
 *
 *   name         = "shop"
 *   integrations = { orders = { lambda = module.orders } }
 *
 *   authorizers = {
 *     login    = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }
 *     partners = { lambda = module.authorizer }
 *   }
 *
 *   routes = {
 *     "GET /orders"   = { integration = "orders", authorization = "login", scopes = ["orders/read"] }
 *     "GET /partners" = { integration = "orders", authorization = "partners" }
 *   }
 * }
 * ```
 *
 * By default, the function answers yes or no, about each request that carries the
 * `Authorization` header:
 *
 * ```python
 * # authorizer/main.py
 * def handler(event, context):
 *     token = event["headers"]["authorization"]  # names of headers come in lowercase
 *     return {"isAuthorized": is_allowed(token)}  # your own check
 * ```
 *
 * Changing the authorizer of a route recreates the route, which is offline for a moment:
 * AWS refuses to delete an authorizer that a route still asks.
 *
 * Whoever keeps an OpenAPI document of the API passes it in `contract` and declares no
 * `routes`: each operation is a route, and its `security` says who may call it. The
 * destinations stay in `integrations`:
 *
 * ```hcl
 * module "api" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/api-gateway/vX.Y.Z"
 *
 *   name         = "shop"
 *   integrations = { orders = { lambda = module.orders }, reports = { lambda = module.reports } }
 *   authorizers  = { login = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } } }
 *
 *   contract = {
 *     openapi     = file("${path.module}/openapi.yaml")
 *     integration = "orders"
 *     operations  = { getReports = { integration = "reports" } }
 *   }
 * }
 * ```
 *
 * ```yaml
 * # openapi.yaml
 * openapi: 3.1.0
 * info:
 *   title: Shop
 *   version: 1.0.0
 * security:
 *   - iam: [] # of each operation that declares none
 * paths:
 *   /orders:
 *     get:
 *       security:
 *         - login: [orders/read]
 *   /reports:
 *     get:
 *       operationId: getReports
 *   /health:
 *     get:
 *       security: [] # public, on purpose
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
 * Each integration of a function has one permission, for every route of the API, and each
 * authorizer of a function has one, only as that authorizer. For a function of another
 * account, set `permission = false`, and its owner writes it, with the `execution_arn` and
 * `authorizer_ids` outputs. The API waits for the answer of a function for at most 30
 * seconds, and 10 for the one of an authorizer, and `plan` warns about a function that may
 * run longer.
 *
 * It is an HTTP API, not a REST one: it takes no AWS WAF, no API key and no quota by client,
 * and validates no request against a contract.
 */

locals {
  # What AWS calls each value of the authorization of a route.
  authorization_types = merge(
    { for key, authorizer in var.authorizers : key => authorizer.jwt == null ? "CUSTOM" : "JWT" },
    { public = "NONE", iam = "AWS_IAM" },
  )

  # The partition and the region come from the ARN of the API, and not from data sources, which
  # Terraform would only read at the apply when the call of the module has depends_on.
  api_arn_parts = split(":", aws_apigatewayv2_api.this.arn)
}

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

resource "aws_apigatewayv2_authorizer" "this" {
  for_each = var.authorizers

  api_id          = aws_apigatewayv2_api.this.id
  name            = "${var.name}-${each.key}"
  authorizer_type = each.value.jwt == null ? "REQUEST" : "JWT"
  # With the answers kept, the route is part of what they are kept by, so that a yes to one route is
  # not a yes to the others.
  identity_sources = each.value.jwt != null ? [each.value.jwt.identity_source] : concat(
    each.value.lambda.identity_sources,
    each.value.lambda.cache_ttl_in_seconds > 0 ? ["$context.routeKey"] : [],
  )

  # The rest is only of a function. The time is always sent: without it, the provider asks AWS to
  # keep the answers for 300 seconds.
  authorizer_uri                    = each.value.lambda == null ? null : "arn:${local.api_arn_parts[1]}:apigateway:${local.api_arn_parts[3]}:lambda:path/2015-03-31/functions/${each.value.lambda.arn}/invocations"
  authorizer_payload_format_version = each.value.lambda == null ? null : each.value.lambda.payload_format_version
  enable_simple_responses           = each.value.lambda == null ? null : each.value.lambda.simple_responses
  authorizer_result_ttl_in_seconds  = each.value.lambda == null ? null : each.value.lambda.cache_ttl_in_seconds

  dynamic "jwt_configuration" {
    for_each = each.value.jwt[*]

    content {
      issuer   = jwt_configuration.value.issuer
      audience = jwt_configuration.value.audience
    }
  }
}

# One integration of AWS for each route, copied from the named one. AWS refuses to delete an
# integration that a route still uses, so one shared by the routes would not survive a rename.
resource "aws_apigatewayv2_integration" "this" {
  for_each = local.routes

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

# AWS refuses to delete an authorizer that a route still asks, and Terraform deletes it before it
# updates the routes. So a route that changes its authorizer is replaced instead: Terraform destroys a
# replaced route before the authorizer it asked. Every route has one of these, because what
# replace_triggered_by names must exist.
resource "terraform_data" "route_authorization" {
  for_each = local.routes

  input = {
    authorization = each.value.authorization
    # The same authorizer as another kind takes another type of route.
    type = local.authorization_types[each.value.authorization]
  }
}

resource "aws_apigatewayv2_route" "this" {
  for_each = local.routes

  api_id    = aws_apigatewayv2_api.this.id
  route_key = each.key
  target    = "integrations/${aws_apigatewayv2_integration.this[each.key].id}"
  # Only a route that says public is open.
  authorization_type   = local.authorization_types[each.value.authorization]
  authorizer_id        = try(aws_apigatewayv2_authorizer.this[each.value.authorization].id, null)
  authorization_scopes = each.value.scopes

  # No route goes live before the function of its authorizer accepts the requests of the API.
  depends_on = [aws_lambda_permission.authorizer]

  lifecycle {
    replace_triggered_by = [terraform_data.route_authorization[each.key]]
  }
}
