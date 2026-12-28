output "arn" {
  description = "ARN of the web ACL, which the module of the protected resource takes."
  value       = aws_wafv2_web_acl.this.arn
}

output "id" {
  description = "ID of the web ACL."
  value       = aws_wafv2_web_acl.this.id
}

output "name" {
  description = "Name of the web ACL."
  value       = aws_wafv2_web_acl.this.name
}

output "capacity" {
  description = "Weight of the rules, in web ACL capacity units (WCU)."
  value       = aws_wafv2_web_acl.this.capacity
}

output "application_integration_url" {
  description = "Address of the AWS SDK for a page that solves a challenge by itself."
  value       = aws_wafv2_web_acl.this.application_integration_url
}

output "log_group_name" {
  description = "Name of the log group of the web ACL, or null without a log."
  value       = one(aws_cloudwatch_log_group.this[*].name)
}

output "log_group_arn" {
  description = "ARN of the log group of the web ACL, or null without a log."
  value       = one(aws_cloudwatch_log_group.this[*].arn)
}
