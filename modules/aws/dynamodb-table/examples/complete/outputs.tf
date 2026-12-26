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

output "provisioned_table_name" {
  description = "Name of the table with provisioned capacity."
  value       = module.provisioned_table.name
}

output "provisioned_table_arn" {
  description = "ARN of the table with provisioned capacity."
  value       = module.provisioned_table.arn
}
