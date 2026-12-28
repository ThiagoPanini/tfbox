/**
 * Creates a REST API of Amazon API Gateway, served at one stage with limits and logs, whose routes
 * call Lambda functions, services of a private network, public URLs and actions of AWS services, or
 * answer by themselves. It does what an HTTP API does not: API keys with a quota for each client, a
 * web ACL of AWS WAF, validation against a contract, a cache, a private endpoint and streamed answers
 * of up to 15 minutes. It is called as the `api-gateway` module is, so an API that only uses what
 * both have changes its `source`. One that needs none of the rest costs less as an HTTP API.
 *
 * Every route says who may call it, and the module has no default: `public` lets anyone in, `iam`
 * only signed requests of an AWS identity, and the name of an authorizer asks it. Without asking for
 * anything else, the API takes 1,000 requests a second, keeps access and error logs for 30 days,
 * speaks TLS 1.2 and 1.3, lets itself into its functions and, behind a `domain`, closes the address
 * that AWS gives it.
 *
 * ```hcl
 * module "api" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/api-gateway-rest/vX.Y.Z"
 *
 *   name = "orders"
 *
 *   integrations = {
 *     orders = { lambda = module.orders }
 *     jobs = {
 *       service = {
 *         subtype    = "SQS-SendMessage"
 *         role_arn   = module.api_role.arn
 *         parameters = { QueueUrl = module.jobs.url, MessageBody = "$request.body" }
 *       }
 *     }
 *   }
 *
 *   authorizers = {
 *     login = { jwt = { issuer = "https://login.example.com", audience = ["orders"] } }
 *   }
 *
 *   routes = {
 *     "GET /orders/{id}" = { integration = "orders", authorization = "login" }
 *     "GET /catalog"     = { integration = "orders", authorization = "login", api_key_required = true }
 *     "POST /jobs"       = { integration = "jobs", authorization = "iam" }
 *   }
 *
 *   usage_plans = {
 *     free = {
 *       quota   = { limit = 10000, period = "MONTH" }
 *       clients = { acme = {}, contoso = {} }
 *     }
 *   }
 *
 *   web_acl = { arn = module.waf.arn }
 *   domain  = { name = "api.example.com", certificate = module.certificate }
 * }
 * ```
 *
 * In this call, `orders` is of the `lambda-function` module, `api_role` of `iam-role`, with a trust
 * policy for `apigateway.amazonaws.com`, `jobs` of `sqs-queue`, `certificate` of `acm-certificate`
 * and `waf` is any regional web ACL. The routes may come from an OpenAPI `contract` instead. The
 * `url` output depends on no route and on no function, so a function may receive it in its
 * environment. There is one stage, `live`: for another environment, call the module again with
 * another `name`. The log groups are named after the API, so two with the same name would collide,
 * also with one of the `api-gateway` module.
 *
 * What changes for whoever comes from the `api-gateway` module:
 *
 * | In `api-gateway` | Here |
 * | --- | --- |
 * | The function receives the event of format 2.0 | Only 1.0: `payload_format_version = "2.0"` is refused |
 * | An authorizer may answer only yes or no | It answers with an IAM policy: `simple_responses = true` is refused |
 * | The API waits up to 30 seconds | 29, or up to 300 with a higher quota of AWS. With `response_streaming`, up to 15 minutes |
 * | `service_discovery` | Refused: a REST API does not reach Cloud Map |
 * | `response_parameters` | Refused: a REST API does not rewrite the answer of a proxy |
 * | `append:` and `remove:` in parameters | Refused: only `overwrite:` |
 * | The address of AWS has no stage | It has: `https://<id>.execute-api.<region>.amazonaws.com/live` |
 * | A path that no route takes gets 404 | It gets 403, with `Missing Authentication Token` |
 * | The module gives `authorizer_ids` | There is no ID: an authorizer is born from an import |
 * | A claim passed in a header arrives as `42` | It arrives as a text of JSON, with quotes: `"42"` |
 * | The browser gets the CORS headers of the API | Behind a proxy, the function or the server writes them. The module puts them in the errors of the API, in the answers of a service and in the fixed ones |
 * | A change made in the console shows in the `plan` | It does not: the routes are in an imported document |
 * | US$ 1.00 a million requests in `us-east-1`, US$ 1.59 in `sa-east-1` | US$ 3.50 and US$ 4.25 |
 *
 * The prices are of December 2026 (https://aws.amazon.com/api-gateway/pricing/).
 *
 * API Gateway writes the logs of every REST API of a region with one role, set in the account, which
 * belongs to none of them. Without it, the first `apply` stops with `CloudWatch Logs role ARN must
 * be set in account settings to enable logging`. Create it once, in a configuration of its own:
 * destroying it takes the logs away from every REST API there. In another region of the same
 * account, set only the `aws_api_gateway_account` there, with the role that exists.
 *
 * ```hcl
 * module "api_gateway_logs" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/iam-role/vX.Y.Z"
 *
 *   name = "api-gateway-logs"
 *
 *   # With no condition on aws:SourceArn or aws:SourceAccount, which API Gateway does not send:
 *   # https://docs.aws.amazon.com/apigateway/latest/developerguide/cross-service-confused-deputy-prevention.html
 *   trust_policy = jsonencode({
 *     Version = "2012-10-17"
 *     Statement = [{
 *       Effect    = "Allow"
 *       Action    = "sts:AssumeRole"
 *       Principal = { Service = "apigateway.amazonaws.com" }
 *     }]
 *   })
 *
 *   existing_policy_arns = { logs = "arn:aws:iam::aws:policy/service-role/AmazonAPIGatewayPushToCloudWatchLogs" }
 * }
 *
 * resource "aws_api_gateway_account" "this" {
 *   cloudwatch_role_arn = module.api_gateway_logs.arn
 * }
 * ```
 *
 * The routes, the destinations and the authorizers are in one OpenAPI document that the module
 * imports. Every change of them shows in the `plan` as an import and a publication replaced,
 * `aws_api_gateway_rest_api_put` and `aws_api_gateway_deployment`, and not as a route. A change made
 * in the console does not show in the `plan`, and the next import undoes it.
 *
 * These changes leave no gap: another function, alias or authorizer under another name, a
 * destination, and the VPC link or the logs that leave. These ones do:
 *
 * - Another `stage_name` changes the address of AWS and moves the domain to the new stage, which is
 *   whole by then. The old one, which the domain leads to until it moves, has no web ACL for a few
 *   seconds, and each route with a `throttling` of its own takes the one of the stage. Routes that ask
 *   for a key may get 403 while the plans move.
 * - Another `web_acl` leaves the stage with none for a few seconds. A new API without `domain` answers
 *   at the address of AWS for a few seconds before its web ACL is on.
 * - A client that moves to another plan keeps its key, and gets 403 for a few seconds.
 * - A renamed client, one that takes or leaves `key` and every client of a renamed API get another
 *   key: each one gets 403 until it has the new one.
 * - A change that replaces a function and keeps its name stops the `apply` with `already exists`,
 *   because the new one comes first, and deletes nothing: give the new one another name.
 * - Renaming the API, with `vpc_link` and a `load_balancer.security_group`, leaves the routes to that
 *   load balancer without an answer for a few minutes, while the new link comes up.
 * - Renaming an integration with `load_balancer.security_group`, such as `site` to `web`, needs its two
 *   rules moved in the state first, or AWS refuses each new rule as a copy of the old one:
 *
 *   ```sh
 *   terraform state mv 'module.api.aws_vpc_security_group_egress_rule.vpc_link["site"]' 'module.api.aws_vpc_security_group_egress_rule.vpc_link["web"]'
 *   terraform state mv 'module.api.aws_vpc_security_group_ingress_rule.load_balancer["site"]' 'module.api.aws_vpc_security_group_ingress_rule.load_balancer["web"]'
 *   ```
 *
 * The module writes no DNS record. The alias of a public domain that it creates takes the `dns_name`
 * and `zone_id` outputs, and a `dualstack` API takes an `AAAA` record besides the `A` one. Do not
 * write it as an item of the `records` of the `route53-zone` call that also has the records that
 * validate the certificate of the domain, which closes a cycle.
 *
 * A private API answers at a name of yours with `domain`. Its record goes in a private hosted zone of
 * the network and points to the endpoint of `execute-api`, not to the domain, which the `vpc` module
 * gives in `interface_endpoint_dns`:
 *
 * ```hcl
 * module "network" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/vpc/vX.Y.Z"
 *
 *   name               = "shop"
 *   cidr_block         = "10.0.0.0/16"
 *   availability_zones = ["us-east-1a", "us-east-1b"]
 *
 *   interface_endpoints = { "execute-api" = {} }
 * }
 *
 * module "api" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/api-gateway-rest/vX.Y.Z"
 *
 *   name         = "shop"
 *   integrations = { orders = { lambda = module.orders } }
 *   routes       = { "$default" = { integration = "orders", authorization = "iam" } }
 *
 *   private = { vpc_endpoint_ids = [module.network.interface_endpoint_ids["execute-api"]] }
 *   # A certificate of ACM in the region of the API, which covers the name.
 *   domain = { name = "shop.internal.example.com", certificate = { arn = var.certificate_arn } }
 * }
 *
 * resource "aws_route53_zone" "internal" {
 *   name = "internal.example.com"
 *
 *   vpc {
 *     vpc_id = module.network.vpc_id
 *   }
 * }
 *
 * resource "aws_route53_record" "api" {
 *   zone_id = aws_route53_zone.internal.zone_id
 *   name    = module.api.domain_name
 *   type    = "A"
 *
 *   alias {
 *     name                   = module.network.interface_endpoint_dns["execute-api"].dns_name
 *     zone_id                = module.network.interface_endpoint_dns["execute-api"].zone_id
 *     evaluate_target_health = true
 *   }
 * }
 * ```
 *
 * Whoever applies also needs permission in CloudFormation, for the keys of the clients, in EC2, for
 * the VPC link that the module creates, `apigateway:AddCertificateToDomain`, to create a domain, and
 * `iam:PassRole` on the role of a service.
 */

# The API, its url and its host read no variable that carries the ARN of a destination or of an authorizer, so that a
# function may receive the URL of the API without a cycle. For Terraform a variable is one node: reading only the
# timeout of an integration would already depend on its function.
resource "aws_api_gateway_rest_api" "this" {
  name        = var.name
  description = var.description == "" ? null : var.description

  api_key_source               = "HEADER"
  binary_media_types           = length(var.binary_media_types) == 0 ? null : var.binary_media_types
  minimum_compression_size     = var.minimum_compression_size_in_bytes
  disable_execute_api_endpoint = local.closed_endpoint
  security_policy              = local.security_policy
  endpoint_access_mode         = "BASIC"

  endpoint_configuration {
    types            = [var.private == null ? "REGIONAL" : "PRIVATE"]
    ip_address_type  = var.private == null ? var.ip_address_type : "dualstack"
    vpc_endpoint_ids = var.private == null ? null : var.private.vpc_endpoint_ids
  }

  tags = var.tags

  timeouts {
    create = "20m"
    update = "20m"
  }
}

resource "aws_api_gateway_deployment" "this" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  triggers    = { document = sha1(aws_api_gateway_rest_api_put.this.body) }

  # AWS deletes no deployment that a stage is on.
  lifecycle {
    create_before_destroy = true
  }
}
