output "address" {
  description = "Address that writes."
  value       = module.database.address
}

output "reader_address" {
  description = "Address that reads."
  value       = module.database.reader_address
}

output "port" {
  description = "Port of the database."
  value       = module.database.port
}

output "secret_arn" {
  description = "ARN of the secret of the database."
  value       = module.database.secret_arn
}

output "ecs_secrets" {
  description = "References to the secret, ready for the `secrets` of an ECS service."
  value       = module.database.ecs_secrets
}

output "engine_version_actual" {
  description = "Version that the cluster is running, the minor that AWS chose."
  value       = module.database.engine_version_actual
}
