output "arn" {
  description = "Load balancer ARN."
  value       = module.load_balancer.arn
}

output "arn_suffix" {
  description = "Final part of the load balancer ARN, which identifies it in the CloudWatch metrics."
  value       = module.load_balancer.arn_suffix
}

output "name" {
  description = "Load balancer name."
  value       = module.load_balancer.name
}

output "dns_name" {
  description = "DNS name of the load balancer, for the alias record of a domain."
  value       = module.load_balancer.dns_name
}

output "zone_id" {
  description = "ID of the Route 53 zone of the DNS name, which an alias record requires."
  value       = module.load_balancer.zone_id
}

output "vpc_id" {
  description = "ID of the VPC of the load balancer."
  value       = module.load_balancer.vpc_id
}

output "http_listener_arn" {
  description = "ARN of the HTTP listener, where the services add their rules."
  value       = module.load_balancer.http_listener_arn
}
