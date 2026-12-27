output "zone_id" {
  description = "Zone ID of the domain."
  value       = module.zone.zone_id
}

output "arn" {
  description = "Zone ARN of the domain."
  value       = module.zone.arn
}

output "name" {
  description = "Domain of the zone."
  value       = module.zone.name
}

output "name_servers" {
  description = "Name servers to which the registrar of the domain has to delegate it."
  value       = module.zone.name_servers
}

output "subdomain_zone_id" {
  description = "Zone ID of the delegated subdomain."
  value       = module.subdomain.zone_id
}

output "subdomain_name_servers" {
  description = "Name servers of the delegated subdomain."
  value       = module.subdomain.name_servers
}
