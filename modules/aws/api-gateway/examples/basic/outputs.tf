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
  description = "Base of the ARNs of the policies that let someone invoke the API, such as `<execution_arn>/*/GET/orders` for one route. It is also the base of the `source_arn` of the permission that the owner of a function of another account writes: `<execution_arn>/*/*`."
  value       = module.api.execution_arn
}

output "url" {
  description = "Address that AWS gives the API, which answers nothing when `execute_api_endpoint` is false. It depends on no route and on no function, so a function may receive it in its environment."
  value       = module.api.url
}

output "host" {
  description = "Host of `url`, without `https://`, for the origin of a content delivery network."
  value       = module.api.host
}

output "stage_name" {
  description = "Name of the stage, which a mapping of a domain written outside of the module asks for."
  value       = module.api.stage_name
}

output "log_group_name" {
  description = "Name of the log group of the access logs, or null when they are off."
  value       = module.api.log_group_name
}

output "log_group_arn" {
  description = "ARN of the log group of the access logs, or null when they are off."
  value       = module.api.log_group_arn
}
