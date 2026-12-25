output "name" {
  description = "Service name."
  value       = aws_ecs_service.this.name
}

output "arn" {
  description = "Service ARN."
  value       = aws_ecs_service.this.arn
}

output "task_definition_arn" {
  description = "ARN of the task definition the service runs, with the revision."
  value       = aws_ecs_task_definition.this.arn
}

output "log_group_name" {
  description = "Name of the log group of the container."
  value       = aws_cloudwatch_log_group.this.name
}

output "log_group_arn" {
  description = "ARN of the log group of the container."
  value       = aws_cloudwatch_log_group.this.arn
}

output "image" {
  description = "Reference of the image the container runs."
  value       = local.image
}
