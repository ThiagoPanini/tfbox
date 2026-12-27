output "name" {
  description = "API name."
  value       = aws_apigatewayv2_api.this.name
}

output "id" {
  description = "API ID, for routes and mappings written outside of the module."
  value       = aws_apigatewayv2_api.this.id
}

output "arn" {
  description = "API ARN."
  value       = aws_apigatewayv2_api.this.arn
}

output "execution_arn" {
  description = "Base of the ARNs of the policies that let someone invoke the API, such as `<execution_arn>/*/GET/orders` for one route. It is also the base of the `source_arn` of the permission that the owner of a function of another account writes: `<execution_arn>/*/*`."
  value       = aws_apigatewayv2_api.this.execution_arn
}

output "url" {
  description = "Address that AWS gives the API, which answers nothing when `execute_api_endpoint` is false. It depends on no route and on no function, so a function may receive it in its environment."
  value       = aws_apigatewayv2_api.this.api_endpoint
}

output "host" {
  description = "Host of `url`, without `https://`, for the origin of a content delivery network."
  value       = trimprefix(aws_apigatewayv2_api.this.api_endpoint, "https://")
}

output "stage_name" {
  description = "Name of the stage, which a mapping of a domain written outside of the module asks for."
  value       = aws_apigatewayv2_stage.this.name
}

output "log_group_name" {
  description = "Name of the log group of the access logs, or null when they are off."
  value       = one(aws_cloudwatch_log_group.this[*].name)
}

output "log_group_arn" {
  description = "ARN of the log group of the access logs, or null when they are off."
  value       = one(aws_cloudwatch_log_group.this[*].arn)
}
