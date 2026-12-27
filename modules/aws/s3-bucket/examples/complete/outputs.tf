output "name" {
  description = "Bucket name."
  value       = module.complete.name
}

output "arn" {
  description = "Bucket ARN."
  value       = module.complete.arn
}

output "bucket_regional_domain_name" {
  description = "Domain name of the bucket in its region."
  value       = module.complete.bucket_regional_domain_name
}

output "ready" {
  description = "Name and ARN of the bucket, known when it can be written in."
  value       = module.complete.ready
}
