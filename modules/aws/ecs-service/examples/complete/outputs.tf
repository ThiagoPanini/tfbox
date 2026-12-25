output "name" {
  description = "Service name."
  value       = module.service.name
}

output "arn" {
  description = "Service ARN."
  value       = module.service.arn
}

output "task_definition_arn" {
  description = "ARN of the task definition the service runs, with the revision."
  value       = module.service.task_definition_arn
}

output "log_group_name" {
  description = "Name of the log group of the container."
  value       = module.service.log_group_name
}

output "log_group_arn" {
  description = "ARN of the log group of the container."
  value       = module.service.log_group_arn
}

output "security_group_id" {
  description = "ID of the security group created for the service."
  value       = module.service.security_group_id
}

output "repository_url" {
  description = "URL of the ECR repository of the image."
  value       = module.service.repository_url
}

output "repository_arn" {
  description = "ARN of the ECR repository of the image."
  value       = module.service.repository_arn
}

output "image" {
  description = "Reference of the image the container runs."
  value       = module.service.image
}
