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

output "service_discovery_arn" {
  description = "ARN of the Cloud Map service where ECS registers the tasks of the service."
  value       = module.service.service_discovery_arn
}

output "web_name" {
  description = "Name of the service behind the Application Load Balancer."
  value       = module.web.name
}

output "target_group_arn" {
  description = "ARN of the target group created for the service behind the Application Load Balancer."
  value       = module.web.target_group_arn
}

output "target_group_arn_suffix" {
  description = "The part of the ARN of the target group that its CloudWatch metrics have in the `TargetGroup` dimension."
  value       = module.web.target_group_arn_suffix
}

output "listener_rule_arn" {
  description = "ARN of the listener rule created for the service behind the Application Load Balancer."
  value       = module.web.listener_rule_arn
}

output "grpc_name" {
  description = "Name of the gRPC service behind the same load balancer."
  value       = module.grpc.name
}

output "tcp_name" {
  description = "Name of the service behind the Network Load Balancer."
  value       = module.tcp.name
}

output "listener_arn" {
  description = "ARN of the listener created for the service behind the Network Load Balancer."
  value       = module.tcp.listener_arn
}

output "site_name" {
  description = "Name of the web server behind the Network Load Balancer."
  value       = module.site.name
}
