locals {
  dns_suffix = local.partition == "aws-cn" ? "amazonaws.com.cn" : "amazonaws.com"

  # Reads nothing that carries the ARN of a function: a function may receive the URL.
  host = (
    var.domain != null ? local.domain_name :
    var.private != null ? "${aws_api_gateway_rest_api.this.id}-${try(var.private.vpc_endpoint_ids[0], "")}.execute-api.${local.region}.${local.dns_suffix}" :
    "${aws_api_gateway_rest_api.this.id}.execute-api.${local.region}.${local.dns_suffix}"
  )
}

output "name" {
  description = "Name of the API."
  value       = aws_api_gateway_rest_api.this.name
}

output "id" {
  description = "ID of the API."
  value       = aws_api_gateway_rest_api.this.id
}

output "arn" {
  description = "ARN of the API, for a policy of IAM."
  value       = aws_api_gateway_rest_api.this.arn
}

output "execution_arn" {
  description = "ARN that `execute-api:Invoke` and a permission of Lambda take, followed by `/<stage>/<METHOD>/<path>`."
  value       = aws_api_gateway_rest_api.this.execution_arn
}

output "url" {
  description = "URL of the API: the one of the domain, with its path, or else the address of AWS, with the stage, which in a private API goes through the first of `private.vpc_endpoint_ids`. It depends on no route and on no function, so a function may receive it."
  value       = "https://${local.host}${var.domain == null ? "/${var.stage_name}" : var.domain.path == "" ? "" : "/${var.domain.path}"}"
}

output "host" {
  description = "Host of `url`, for the origin of a CloudFront distribution."
  value       = local.host
}

output "stage_name" {
  description = "Name of the stage. Whoever takes it waits until the API is live."
  value       = aws_api_gateway_stage.this.stage_name
}

output "domain_name" {
  description = "Custom domain of the API, or null without `domain`."
  value       = local.domain_name
}

output "domain_id" {
  description = "ID of a private domain, the one the module creates or the given `domain.id`, which another private API takes in `domain.id`, or null."
  value       = var.private == null || var.domain == null ? null : var.domain.certificate == null ? var.domain.id : aws_api_gateway_domain_name.this[0].domain_name_id
}

output "dns_name" {
  description = "Name that a DNS record of the domain points to, or null when the module creates no public domain: the record of a private one points to the endpoint of the network."
  value       = var.private == null ? one(aws_api_gateway_domain_name.this[*].regional_domain_name) : null
}

output "zone_id" {
  description = "Route 53 zone of `dns_name`, for an alias record, or null."
  value       = var.private == null ? one(aws_api_gateway_domain_name.this[*].regional_zone_id) : null
}

output "vpc_link_id" {
  description = "ID of the VPC link, the one the module creates or the given `vpc_link_id`, or null."
  value       = local.vpc_link_id
}

output "vpc_link_security_group_id" {
  description = "ID of the security group of the VPC link that the module creates, to write its own rules, or null."
  value       = one(aws_security_group.vpc_link[*].id)
}

output "log_group_name" {
  description = "Name of the log group of the access logs, or null when they are off."
  value       = one(aws_cloudwatch_log_group.access[*].name)
}

output "log_group_arn" {
  description = "ARN of the log group of the access logs, or null when they are off."
  value       = one(aws_cloudwatch_log_group.access[*].arn)
}

output "client_key_ids" {
  description = "ID of the key of each client of `usage_plans`, by name. The value of a key, which the module never has, is read with `aws apigateway get-api-key --api-key <id> --include-value --query value --output text`."
  value       = { for client, own in local.clients : client => own.key == null ? aws_cloudformation_stack.client[client].outputs["KeyId"] : own.key.id }
}
