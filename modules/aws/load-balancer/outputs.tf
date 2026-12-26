output "arn" {
  description = "Load balancer ARN."
  value       = aws_lb.this.arn
}

output "arn_suffix" {
  description = "Final part of the load balancer ARN, which identifies it in the CloudWatch metrics."
  value       = aws_lb.this.arn_suffix
}

output "name" {
  description = "Load balancer name."
  value       = aws_lb.this.name
}

output "dns_name" {
  description = "DNS name of the load balancer, for the alias record of a domain."
  value       = aws_lb.this.dns_name
}

output "zone_id" {
  description = "ID of the Route 53 zone of the DNS name, which an alias record requires."
  value       = aws_lb.this.zone_id
}

output "vpc_id" {
  description = "ID of the VPC of the load balancer."
  value       = aws_lb.this.vpc_id
}

output "security_group_id" {
  description = "ID of the security group created for the load balancer, or null when there is none."
  value       = one(aws_security_group.this[*].id)
}

output "https_listener_arn" {
  description = "ARN of the HTTPS listener, where the services add their rules, or null when there is none."
  value       = one(aws_lb_listener.https[*].arn)
}

output "http_listener_arn" {
  description = "ARN of the HTTP listener, or null when there is none. The services only add their rules to it when it does not redirect to HTTPS."
  value       = one(aws_lb_listener.http[*].arn)
}
