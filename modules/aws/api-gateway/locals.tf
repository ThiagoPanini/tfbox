locals {
  # The methods of an OpenAPI document that API Gateway takes.
  http_methods = ["delete", "get", "head", "options", "patch", "post", "put"]

  # The contract, in JSON or YAML. JSON first, because YAML refuses some of its escapes, such as \/.
  document = var.contract == null ? null : try(jsondecode(var.contract.openapi), yamldecode(var.contract.openapi), null)

  # Each operation of the contract, by its route key.
  operations = merge([
    for path, item in try(merge(local.document.paths, {}), {}) : {
      for method, operation in item : "${upper(method)} ${path}" => {
        # What contract.operations says of this one, by its operationId or by its route key.
        settings = try(
          var.contract.operations[operation.operationId],
          var.contract.operations["${upper(method)} ${path}"],
          { integration = null, throttling = null },
        )
        security = try(operation.security, local.document.security, null)
      } if contains(local.http_methods, method)
    } if startswith(path, "/") && can(keys(item))
  ]...)

  # The operations of the contract, in the form of routes.
  contract_routes = { for key, operation in local.operations : key => {
    integration = operation.settings.integration == null ? var.contract.integration : operation.settings.integration
    # An empty list, [], leaves the route public, and not any other empty thing. Otherwise, the one scheme
    # names who authorizes it, and lists its scopes.
    authorization = try(jsonencode(operation.security) == "[]" ? "public" : one(keys(one(operation.security))), null)
    scopes        = try(compact(flatten(values(one(operation.security)))), [])
    throttling    = operation.settings.throttling
  } }

  routes = merge(var.routes, local.contract_routes)

  # The VPC link of the private destinations: the one the module creates, or the one that exists.
  vpc_link_id = var.vpc_link == null ? var.vpc_link_id : aws_apigatewayv2_vpc_link.this[0].id

  # The domain the API answers at: the one the module creates, known only once AWS has it, or the given one.
  domain_name = var.domain == null ? null : var.domain.certificate == null ? var.domain.name : aws_apigatewayv2_domain_name.this[0].id
}
