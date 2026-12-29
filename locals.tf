locals {
  # From the API and not from data sources, which wait for the apply when the call has depends_on.
  partition  = try(split(":", aws_api_gateway_rest_api.this.execution_arn)[1], null)
  region     = aws_api_gateway_rest_api.this.region
  account_id = try(split(":", aws_api_gateway_rest_api.this.execution_arn)[4], null)

  # TLS 1.2 and 1.3, forward secrecy and post-quantum keys: the pair of the policy of the load-balancer module.
  security_policy = "SecurityPolicy_TLS13_1_2_PFS_PQ_2025_09"
  closed_endpoint = !coalesce(var.execute_api_endpoint, var.domain == null)

  http_methods = ["delete", "get", "head", "options", "patch", "post", "put"]

  document = var.contract == null ? null : try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)

  # Each operation of the contract, by METHOD /path, with what differs for it, named by operationId or by that key.
  contract_operations = merge([
    for path, item in try(merge(local.document.paths, {}), {}) : {
      for field, operation in item : "${field == "x-amazon-apigateway-any-method" ? "ANY" : upper(field)} ${path}" => {
        operation_id = try(operation.operationId, null)
        settings = try(
          var.contract.operations[operation.operationId],
          var.contract.operations["${field == "x-amazon-apigateway-any-method" ? "ANY" : upper(field)} ${path}"],
          { integration = null, api_key_required = false, throttling = null, cache = null },
        )
        # A REST API does not read the security of the root.
        security  = try(operation.security, local.document.security, [])
        annotated = can(operation["x-amazon-apigateway-integration"])
      } if contains(concat(local.http_methods, ["x-amazon-apigateway-any-method"]), field)
    } if startswith(path, "/") && can(keys(item))
  ]...)

  # The schemes of the document that ask for the key of a client, and for no authorizer. api_key is the name AWS
  # exports it with. A scheme with an authorizer is never one, also when its token comes in x-api-key.
  key_schemes = concat(["api_key"], [
    for name, scheme in try(merge(local.document.components.securitySchemes, {}), {}) : name
    if try(scheme.type == "apiKey" && lower(scheme.name) == "x-api-key", false) && !contains(concat(["iam"], keys(var.authorizers)), name) &&
    !can(scheme["x-amazon-apigateway-authorizer"]) && !can(scheme["x-amazon-apigateway-authtype"])
  ])

  clients = merge([for plan, settings in var.usage_plans : { for client, own in settings.clients : client => merge(own, { plan = plan }) }]...)

  domain_name = var.domain == null ? null : var.domain.certificate == null ? var.domain.name : aws_api_gateway_domain_name.this[0].domain_name

  vpc_link_id = var.vpc_link == null ? var.vpc_link_id : aws_apigatewayv2_vpc_link.this[0].id

  # A function of this account is named by a stage variable, whose name takes no hyphen.
  stage_variable = { for key in keys(var.integrations) : key => replace(key, "-", "_") }
}
