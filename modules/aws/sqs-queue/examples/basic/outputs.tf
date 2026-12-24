output "name" {
  description = "Queue name."
  value       = module.queue.name
}

output "arn" {
  description = "Queue ARN."
  value       = module.queue.arn
}

output "url" {
  description = "Queue URL."
  value       = module.queue.url
}
