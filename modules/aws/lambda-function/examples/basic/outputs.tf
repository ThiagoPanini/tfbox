output "name" {
  description = "Function name."
  value       = module.function.name
}

output "arn" {
  description = "Function ARN."
  value       = module.function.arn
}

output "role_arn" {
  description = "ARN of the role the function runs with."
  value       = module.function.role_arn
}
