output "name" {
  description = "Cluster name, given only after the capacity providers are associated."
  value       = aws_ecs_cluster.this.name

  # A service created before the association would find no default strategy, be
  # placed on EC2 and never start, without an error.
  depends_on = [aws_ecs_cluster_capacity_providers.this]
}

output "arn" {
  description = "Cluster ARN, given only after the capacity providers are associated."
  value       = aws_ecs_cluster.this.arn

  # For the same reason as the name.
  depends_on = [aws_ecs_cluster_capacity_providers.this]
}

output "namespace_id" {
  description = "ID of the namespace of `service_discovery`, which the `service_discovery` of the `ecs-service` module takes, or null when there is none."
  value       = one(aws_service_discovery_private_dns_namespace.this[*].id)
}
