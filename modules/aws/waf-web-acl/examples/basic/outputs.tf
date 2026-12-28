output "arn" {
  description = "ARN of the web ACL."
  value       = module.web_acl.arn
}

output "capacity" {
  description = "Weight of the rules, in WCU."
  value       = module.web_acl.capacity
}

output "log_group_name" {
  description = "Name of the log group of the web ACL."
  value       = module.web_acl.log_group_name
}
