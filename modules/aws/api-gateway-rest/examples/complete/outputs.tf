output "name" {
  description = "Name of the API."
  value       = module.api.name
}

output "id" {
  description = "ID of the API."
  value       = module.api.id
}

output "arn" {
  description = "ARN of the API, for a policy of IAM and a web ACL."
  value       = module.api.arn
}

output "execution_arn" {
  description = "ARN that `execute-api:Invoke` and a permission of Lambda take, followed by `/<stage>/<METHOD>/<path>`."
  value       = module.api.execution_arn
}

output "url" {
  description = "URL of the API: the one of the domain, with its path, or else the address of AWS, with the stage."
  value       = module.api.url
}

output "host" {
  description = "Host of `url`, for the origin of a CloudFront distribution."
  value       = module.api.host
}

output "stage_name" {
  description = "Name of the stage."
  value       = module.api.stage_name
}

output "domain_name" {
  description = "Custom domain of the API, or null without `domain`."
  value       = module.api.domain_name
}

output "domain_id" {
  description = "ID of a private domain, the one the module creates or the given `domain.id`, which another private API takes in `domain.id`, or null."
  value       = module.api.domain_id
}

output "dns_name" {
  description = "Name that a DNS record of the domain points to, or null when the module creates no public domain: the record of a private one points to the endpoint of the network."
  value       = module.api.dns_name
}

output "zone_id" {
  description = "Route 53 zone of `dns_name`, for an alias record, or null."
  value       = module.api.zone_id
}

output "vpc_link_id" {
  description = "ID of the VPC link, the one the module creates or the given `vpc_link_id`, or null."
  value       = module.api.vpc_link_id
}

output "vpc_link_security_group_id" {
  description = "ID of the security group of the VPC link that the module creates, to write its own rules, or null."
  value       = module.api.vpc_link_security_group_id
}

output "log_group_name" {
  description = "Name of the log group of the access logs, or null when they are off."
  value       = module.api.log_group_name
}

output "log_group_arn" {
  description = "ARN of the log group of the access logs, or null when they are off."
  value       = module.api.log_group_arn
}

output "client_key_ids" {
  description = "ID of the key of each client of `usage_plans`, by name. The value of a key is read with `aws apigateway get-api-key --include-value`."
  value       = module.api.client_key_ids
}

output "proof" {
  description = "Answers of the one-time proof: the checks that `failed`, which must be none, and the ones that `passed`."
  value       = jsondecode(nonsensitive(aws_lambda_invocation.proof.result))
}
