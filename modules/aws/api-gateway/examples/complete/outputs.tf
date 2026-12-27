output "name" {
  description = "API name."
  value       = module.api.name
}

output "id" {
  description = "API ID, for routes and mappings written outside of the module."
  value       = module.api.id
}

output "arn" {
  description = "API ARN."
  value       = module.api.arn
}

output "execution_arn" {
  description = "Base of the ARNs of the policies that let someone invoke the API, such as `<execution_arn>/*/GET/orders` for one route. It is also the base of the `source_arn` of the permission that the owner of a function of another account writes: `<execution_arn>/*/*` for the function of an integration, and `<execution_arn>/authorizers/<authorizer ID>` for the one of an authorizer."
  value       = module.api.execution_arn
}

output "url" {
  description = "Address of the API: the one of `domain`, followed by its `path`, or, without `domain`, the one that AWS gives the API, which answers nothing when `execute_api_endpoint` is false. It depends on no route and on no function, so a function may receive it in its environment."
  value       = module.api.url
}

output "host" {
  description = "Host of `url`, without `https://` or path, for the origin of a content delivery network. The network must not pass on the `Host` header of its callers, or API Gateway does not know the request."
  value       = module.api.host
}

output "stage_name" {
  description = "Name of the stage, which a mapping of a domain written outside of the module asks for. Turning the access logs on or off recreates the stage: remove such a mapping before."
  value       = module.api.stage_name
}

output "domain_name" {
  description = "Domain of `domain`, or null without one. A domain that the module creates is only known once it exists, so another API may take it in its `domain.name`, in the same `apply`, to share it on another path."
  value       = module.api.domain_name
}

output "dns_name" {
  description = "Name that the alias record of the domain points at, with `zone_id`, or null when the module creates no domain. A `dualstack` API takes an `AAAA` record besides the `A` one."
  value       = module.api.dns_name
}

output "zone_id" {
  description = "Zone of `dns_name`, for the alias record of the domain, or null when the module creates no domain. It is a zone of API Gateway, and not the one the record goes in."
  value       = module.api.zone_id
}

output "vpc_link_id" {
  description = "ID of the VPC link of the private integrations: the one the module creates, or `vpc_link_id`, or null without one. Another API of this module takes it in `vpc_link_id`."
  value       = module.api.vpc_link_id
}

output "vpc_link_security_group_id" {
  description = "ID of the security group of the VPC link that the module creates, or null when it creates none. What is behind the link lets it in by this ID, and the group needs a rule that lets the link out to it, which the module writes only with `load_balancer.security_group`."
  value       = module.api.vpc_link_security_group_id
}

output "authorizer_ids" {
  description = "ID of each authorizer of `authorizers`, by name, for routes written outside of the module. Stop asking one in them before it leaves `authorizers`: AWS refuses to delete an authorizer that a route still asks."
  value       = module.api.authorizer_ids
}

output "log_group_name" {
  description = "Name of the log group of the access logs, or null when they are off."
  value       = module.api.log_group_name
}

output "log_group_arn" {
  description = "ARN of the log group of the access logs, or null when they are off."
  value       = module.api.log_group_arn
}
