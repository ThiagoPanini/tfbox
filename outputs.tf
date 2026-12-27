locals {
  # Only one of the two exists.
  service = one(concat(aws_ecs_service.this, aws_ecs_service.autoscaled))
}

output "name" {
  description = "Service name."
  value       = local.service.name
}

output "arn" {
  description = "Service ARN."
  value       = local.service.arn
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

output "security_group_id" {
  description = "ID of the security group created for the service, or null when there is none."
  value       = one(aws_security_group.this[*].id)
}

output "repository_url" {
  description = "URL of the ECR repository of the image, or null when the image is a ready one."
  value       = one(aws_ecr_repository.this[*].repository_url)
}

output "repository_arn" {
  description = "ARN of the ECR repository of the image, or null when the image is a ready one."
  value       = one(aws_ecr_repository.this[*].arn)
}

output "image" {
  description = "Reference of the image the container runs."
  value       = local.image
}

output "target_group_arn" {
  description = "ARN of the target group created for the service, or null when there is none."
  value       = one(aws_lb_target_group.this[*].arn)
}

output "target_group_arn_suffix" {
  description = "The part of the ARN of the created target group that its CloudWatch metrics have in the `TargetGroup` dimension, or null when there is none."
  value       = one(aws_lb_target_group.this[*].arn_suffix)
}

output "listener_rule_arn" {
  description = "ARN of the listener rule created for the service, or null when there is none."
  value       = one(aws_lb_listener_rule.this[*].arn)
}

output "listener_arn" {
  description = "ARN of the listener created for the service in a Network Load Balancer, or null when there is none."
  value       = one(aws_lb_listener.this[*].arn)
}

output "service_discovery_arn" {
  description = "ARN of the Cloud Map service where ECS registers the tasks, which an integration of the `api-gateway` module takes in `service_discovery.arn`, or null when there is none."
  value       = one(aws_service_discovery_service.this[*].arn)
}
