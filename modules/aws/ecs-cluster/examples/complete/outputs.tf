output "name" {
  description = "Cluster name."
  value       = module.cluster.name
}

output "arn" {
  description = "Cluster ARN."
  value       = module.cluster.arn
}
