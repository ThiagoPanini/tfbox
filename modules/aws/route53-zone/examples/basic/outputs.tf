output "zone_id" {
  description = "Zone ID."
  value       = module.zone.zone_id
}

output "arn" {
  description = "Zone ARN."
  value       = module.zone.arn
}

output "name" {
  description = "Zone name."
  value       = module.zone.name
}

output "name_servers" {
  description = "Name servers to which the registrar of the domain has to delegate it."
  value       = module.zone.name_servers
}
