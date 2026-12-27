output "arn" {
  description = "Certificate ARN."
  value       = module.certificate.arn
}

output "validation_records" {
  description = "Records that prove the domains."
  value       = module.certificate.validation_records
}
