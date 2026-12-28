output "address" {
  description = "Address of the database."
  value       = module.database.address
}

output "port" {
  description = "Port of the database."
  value       = module.database.port
}

output "secret_arn" {
  description = "ARN of the secret that RDS keeps."
  value       = module.database.secret_arn
}

output "ecs_secrets" {
  description = "References to the secret, ready for the `secrets` of an ECS service."
  value       = module.database.ecs_secrets
}

output "log_group_names" {
  description = "Names of the log groups of the database."
  value       = module.database.log_group_names
}
