output "name" {
  description = "Table name."
  value       = module.table.name
}

output "arn" {
  description = "Table ARN."
  value       = module.table.arn
}

output "id" {
  description = "Table ID."
  value       = module.table.id
}

output "stream_arn" {
  description = "Stream ARN."
  value       = module.table.stream_arn
}
