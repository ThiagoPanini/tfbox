output "name" {
  description = "Topic name, with the .fifo suffix when the topic is FIFO."
  value       = aws_sns_topic.this.name
}

output "arn" {
  description = "Topic ARN."
  value       = aws_sns_topic.this.arn
}

output "id" {
  description = "Topic ID, which SNS makes equal to the ARN."
  value       = aws_sns_topic.this.id
}
