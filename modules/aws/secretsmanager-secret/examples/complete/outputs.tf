output "arn" {
  description = "ARN of the secret."
  value       = module.secret.arn
}

output "ecs_secrets" {
  description = "Reference to each key, for the secrets of an ECS service."
  value       = module.secret.ecs_secrets
}

output "version_ids" {
  description = "Version of each key that Terraform writes."
  value       = module.secret.version_ids
}

output "replica_arns" {
  description = "ARN of each replica of the secret that is copied to another region."
  value       = module.replicated.replica_arns
}
