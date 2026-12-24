output "name" {
  description = "Role name."
  value       = module.role.name
}

output "arn" {
  description = "Role ARN."
  value       = module.role.arn
}

output "policy_arns" {
  description = "ARNs of the policies created from the templates, by template name."
  value       = module.role.policy_arns
}
