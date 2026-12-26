output "name" {
  description = "Queue name, with the .fifo suffix when the queue is FIFO."
  value       = aws_sqs_queue.this.name
}

output "arn" {
  description = "Queue ARN."
  value       = aws_sqs_queue.this.arn
}

output "url" {
  description = "Queue URL, which the SQS API uses to identify the queue."
  value       = aws_sqs_queue.this.url
}

output "dead_letter_queue_arn" {
  description = "Dead-letter queue ARN, or null when there is none."
  value       = one(aws_sqs_queue.dead_letter[*].arn)
}
