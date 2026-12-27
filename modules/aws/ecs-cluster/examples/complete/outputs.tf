output "name" {
  description = "Cluster name."
  value       = module.cluster.name
}

output "arn" {
  description = "Cluster ARN."
  value       = module.cluster.arn
}

output "namespace_id" {
  description = "ID of the list of addresses of the services."
  value       = module.cluster.namespace_id
}
