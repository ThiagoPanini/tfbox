/**
 * Creates an HTTP API of API Gateway whose routes call Lambda functions, services of a private
 * network, public URLs and actions of AWS services, with a limit of requests and access
 * logs. Every route says who may call it, and the module has no default: `public` lets
 * anyone in, `iam` only requests signed by who is allowed `execute-api:Invoke` on the
 * route, and the name of an authorizer asks it. A route without `authorization` stops the
 * `plan`.
 *
 * The functions, the services and their roles come from outside, as the role of an action does.
 * `integrations` names each destination, and `routes`, or a `contract`, says which one each
 * route calls. The whole `lambda-function` module fits in the `lambda` of an integration,
 * and the module lets the API invoke the function. The `url` output depends on no route and
 * on no function, so a function may receive it in its environment:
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
 * A route may also run an action of an AWS service, such as sending the body of the request
 * to a queue, with no function in the middle. API Gateway runs it as a role of yours, which
 * whoever applies must be allowed to pass (`iam:PassRole`):
 *
 * ```hcl
 * module "jobs" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/sqs-queue/vX.Y.Z"
 *
 *   name = "shop-jobs"
 * }
 *
 * # With no condition on aws:SourceAccount or aws:SourceArn, which API Gateway does not send:
 * # with one, it cannot assume the role.
 * resource "aws_iam_role" "jobs" {
 *   name = "shop-jobs"
 *
 *   assume_role_policy = jsonencode({
 *     Version = "2012-10-17"
 *     Statement = [{
 *       Effect    = "Allow"
 *       Action    = "sts:AssumeRole"
 *       Principal = { Service = "apigateway.amazonaws.com" }
 *     }]
 *   })
 * }
 *
 * resource "aws_iam_role_policy" "jobs" {
 *   name = "shop-jobs"
 *   role = aws_iam_role.jobs.id
 *
 *   policy = jsonencode({
 *     Version   = "2012-10-17"
 *     Statement = [{ Effect = "Allow", Action = "sqs:SendMessage", Resource = module.jobs.arn }]
 *   })
 * }
 *
 * module "api" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/api-gateway/vX.Y.Z"
 *
 *   name = "shop"
 *
 *   integrations = {
 *     jobs = {
 *       service = {
 *         subtype  = "SQS-SendMessage"
 *         role_arn = aws_iam_role.jobs.arn
 *         parameters = {
 *           QueueUrl    = module.jobs.url
 *           MessageBody = "$request.body"
 *         }
 *       }
 *     }
 *   }
 *
 *   routes = { "POST /jobs" = { integration = "jobs", authorization = "iam" } }
 * }
 * ```
 *
 * A service of a private network, such as one of the `ecs-service` module, is reached through
 * a VPC link, which `vpc_link` creates, with a security group of its own. Behind a load balancer,
 * `load_balancer` names a listener of it. Without one, the containers register in AWS Cloud Map,
 * and `service_discovery` names its service. The `orders` service below is behind an internal
 * `load-balancer`, and `portal` has none:
 *
 * ```hcl
 * module "api" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/api-gateway/vX.Y.Z"
 *
 *   name     = "shop"
 *   vpc_link = { vpc_id = var.vpc_id, subnet_ids = var.subnet_ids }
 *
 *   integrations = {
 *     orders = {
 *       load_balancer = {
 *         listener_arn   = module.load_balancer.https_listener_arn
 *         server_name    = "orders.example.com" # the host of the rule of the service
 *         security_group = { id = module.load_balancer.security_group_id }
 *       }
 *     }
 *     portal = { service_discovery = { arn = module.portal.service_discovery_arn } }
 *   }
 *
 *   routes = {
 *     "ANY /orders/{proxy+}" = { integration = "orders", authorization = "iam" }
 *     "ANY /portal/{proxy+}" = { integration = "portal", authorization = "iam" }
 *   }
 * }
 * ```
 *
 * The `orders` service does not change because of the API. Its load balancer, which stays
 * internal, takes `ingress_rules = {}`, because the module writes the rule that lets the link in,
 * and its certificate must come from a public authority. The `portal` service takes
 * `service_discovery = { namespace_id = module.cluster.namespace_id, security_group = { id =
 * module.api.vpc_link_security_group_id } }`, and `ecs-service` writes the rules between the link
 * and its tasks. The documentation of `ecs-service` shows both services whole. With `vpc_link`,
 * whoever applies also needs permission in EC2, for the security group of the link and its rules.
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
 * The API may answer at a domain of yours, whole or on a path of it, which `domain` names. With
 * `domain.certificate`, the module creates the domain, and without it, it maps the API to one
 * that exists, such as the one of another API of this module, with `domain = { name =
 * module.shop.domain_name, path = "reports" }`. Behind a domain, the address of AWS is closed,
 * and `url` and `host` are those of the domain. To create the domain, whoever applies also needs
 * `apigateway:AddCertificateToDomain`.
 *
 * The module writes no DNS record. The alias to a domain that it creates takes the `dns_name` and
 * `zone_id` outputs, and a `dualstack` API takes an `AAAA` record besides the `A` one:
 *
 * ```hcl
 * module "api" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/api-gateway/vX.Y.Z"
 *
 *   name         = "shop"
 *   integrations = { orders = { lambda = module.orders } }
 *   routes       = { "GET /orders" = { integration = "orders", authorization = "iam" } }
 *
 *   # A certificate of ACM in the region of the API, already issued, which covers the name.
 *   domain = { name = "api.example.com", certificate = { arn = var.certificate_arn } }
 * }
 *
 * resource "aws_route53_record" "api" {
 *   zone_id = var.zone_id # such as the output zone_id of the route53-zone module
 *   name    = "api.example.com"
 *   type    = "A"
 *
 *   alias {
 *     name                   = module.api.dns_name
 *     zone_id                = module.api.zone_id
 *     evaluate_target_health = false
 *   }
 * }
 * ```
 *
 * Do not write this alias as an item of the `records` of the `route53-zone` call that also has
 * the records that validate the certificate of the domain: the certificate waits for them, the
 * domain waits for the certificate and the alias waits for the domain, which closes a cycle.
 *
 * Without `throttling`, each route takes 1,000 requests a second, with bursts of 500. It is
 * the limit of each route, not of the whole API.
 *
 * Access logs are on and kept for 30 days. With them, whoever applies also needs the
 * permissions of the log delivery of CloudWatch, such as `logs:CreateLogDelivery`,
 * `logs:PutResourcePolicy` and `logs:DescribeResourcePolicies`. AWS may refuse the stage
 * right after the API is created, with `Cannot find log delivery`: apply again. Turning
 * the logs on or off recreates the stage, and the mapping of `domain` with it, and the API is
 * offline for a moment.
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
  # Terraform would only read at the apply when the call of the module has depends_on. A simulated
  # provider gives an ARN without them, and only the authorizers of a function use them.
  partition = try(split(":", aws_apigatewayv2_api.this.arn)[1], null)
  region    = try(split(":", aws_apigatewayv2_api.this.arn)[3], null)

  # The destination of each route, copied from the integration that the route names.
  destinations = { for key, route in local.routes : key => var.integrations[route.integration] }

  # Whether the destination of each route is in the private network, which the VPC link reaches.
  in_private_network = { for key, destination in local.destinations : key => destination.load_balancer != null || destination.service_discovery != null }

  # The name on the certificate of the load balancer of each route, or null.
  server_names = { for key, destination in local.destinations : key => destination.load_balancer == null ? null : destination.load_balancer.server_name }
}

# Reads no variable that carries the ARN of a destination or of an authorizer, so that a function may
# receive the URL of the API in its environment without a cycle. The domain carries the ARN of its
# certificate, which takes nothing from the API.
resource "aws_apigatewayv2_api" "this" {
  name            = var.name
  description     = var.description
  protocol_type   = "HTTP"
  ip_address_type = var.ip_address_type
  # Behind a domain, the address of AWS would be a second door, open to whatever the routes are.
  disable_execute_api_endpoint = !coalesce(var.execute_api_endpoint, var.domain == null)

  dynamic "cors_configuration" {
    for_each = var.cors[*]

    content {
      allow_origins     = cors_configuration.value.allow_origins
      allow_methods     = cors_configuration.value.allow_methods
      allow_headers     = cors_configuration.value.allow_headers
      expose_headers    = cors_configuration.value.expose_headers
      max_age           = cors_configuration.value.max_age_in_seconds
      allow_credentials = cors_configuration.value.allow_credentials
    }
  }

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
  authorizer_uri                    = each.value.lambda == null ? null : "arn:${local.partition}:apigateway:${local.region}:lambda:path/2015-03-31/functions/${each.value.lambda.arn}/invocations"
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

# AWS wants every parameter of a service in each update of its integration, and the provider only
# sends what changed (https://github.com/hashicorp/terraform-provider-aws/issues/22647). So the
# integration is replaced when its role or a parameter changes, and its route with it. Every route has
# one of these, because what replace_triggered_by names must exist.
resource "terraform_data" "service_action" {
  for_each = local.destinations

  input = each.value.service
}

# One integration of AWS for each route, copied from the named one. AWS refuses to delete an
# integration that a route still uses, so one shared by the routes would not survive a rename.
resource "aws_apigatewayv2_integration" "this" {
  for_each = local.destinations

  api_id              = aws_apigatewayv2_api.this.id
  integration_type    = each.value.lambda != null || each.value.service != null ? "AWS_PROXY" : "HTTP_PROXY"
  integration_subtype = each.value.service != null ? each.value.service.subtype : null
  credentials_arn     = each.value.service != null ? each.value.service.role_arn : null
  # An action of a service has no method and no address of its own.
  integration_method = each.value.service != null ? null : each.value.lambda != null ? "POST" : "ANY"
  integration_uri    = try(each.value.lambda.arn, each.value.load_balancer.listener_arn, each.value.service_discovery.arn, each.value.http.url, null)
  connection_type    = local.in_private_network[each.key] ? "VPC_LINK" : "INTERNET"
  connection_id      = local.in_private_network[each.key] ? local.vpc_link_id : null
  # HTTP destinations and actions of services have only the format 1.0.
  payload_format_version = each.value.lambda == null ? "1.0" : each.value.lambda.payload_format_version
  # Seconds times 1000 is not always a whole number for Terraform, and the provider takes nothing else.
  timeout_milliseconds = floor(each.value.timeout_in_seconds * 1000 + 0.5)
  # With a name, the load balancer also receives it as the host, for a rule of its listener by host.
  request_parameters = each.value.service != null ? each.value.service.parameters : merge(
    each.value.request_parameters,
    { for name in local.server_names[each.key][*] : "overwrite:header.Host" => name },
  )

  dynamic "tls_config" {
    for_each = local.server_names[each.key][*]

    content {
      server_name_to_verify = tls_config.value
    }
  }

  dynamic "response_parameters" {
    for_each = each.value.response_parameters

    content {
      status_code = response_parameters.key
      mappings    = response_parameters.value
    }
  }

  # No route goes live before its function accepts the requests of the API, or before the link may
  # reach its load balancer.
  depends_on = [
    aws_lambda_permission.integration,
    aws_vpc_security_group_egress_rule.vpc_link,
    aws_vpc_security_group_ingress_rule.load_balancer,
  ]

  lifecycle {
    replace_triggered_by = [terraform_data.service_action[each.key]]
  }
}

# AWS refuses to delete an authorizer that a route still asks, and Terraform deletes it before it
# updates the routes. So a route that changes its authorizer is replaced instead: Terraform destroys a
# replaced route before the authorizer it asked. Every route has one of these, because what
# replace_triggered_by names must exist. The same goes for a replaced integration, which AWS does not
# delete while a route uses it.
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
    replace_triggered_by = [
      terraform_data.route_authorization[each.key],
      aws_apigatewayv2_integration.this[each.key].id,
    ]
  }
}
