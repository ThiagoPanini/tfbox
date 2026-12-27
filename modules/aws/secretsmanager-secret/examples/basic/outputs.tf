output "arn" {
  description = "ARN of the secret."
  value       = module.secret.arn
}

output "ecs_secrets" {
  description = "Reference to each key, for the secrets of an ECS service."
  value       = module.secret.ecs_secrets
}
