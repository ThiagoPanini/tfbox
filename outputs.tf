output "name" {
  description = "Table name."
  value       = aws_dynamodb_table.this.name
}

output "arn" {
  description = "Table ARN."
  value       = aws_dynamodb_table.this.arn
}

output "id" {
  description = "Table ID, which is the table name."
  value       = aws_dynamodb_table.this.id
}

output "stream_arn" {
  description = "Stream ARN, or null when there is none."
  # DynamoDB keeps reporting the last stream for a while after it is turned off.
  value = var.stream == null ? null : aws_dynamodb_table.this.stream_arn
}

output "index_arns" {
  description = "ARN of each global index, by its name. Empty without indexes. A policy that only names the table gets `AccessDenied` when it queries an index: name the ARN of the index too."
  value       = { for name in keys(var.global_secondary_indexes) : name => "${aws_dynamodb_table.this.arn}/index/${name}" }
}
