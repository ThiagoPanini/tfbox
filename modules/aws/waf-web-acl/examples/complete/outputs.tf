output "arn" {
  description = "ARN of the regional web ACL."
  value       = module.regional.arn
}

output "capacity" {
  description = "Weight of the rules of the regional web ACL, in WCU."
  value       = module.regional.capacity
}

output "application_integration_url" {
  description = "Address of the AWS SDK that solves a challenge of the regional web ACL."
  value       = module.regional.application_integration_url
}

output "log_group_arn" {
  description = "ARN of the log group of the regional web ACL."
  value       = module.regional.log_group_arn
}

output "cloudfront_arn" {
  description = "ARN of the web ACL of CloudFront."
  value       = module.cloudfront.arn
}
