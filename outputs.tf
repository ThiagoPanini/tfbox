output "arn" {
  description = "Certificate ARN, which is only known after AWS issues the certificate."
  value       = aws_acm_certificate_validation.this.certificate_arn
}

output "validation_records" {
  description = "Records that prove the domains, each with `name`, `type` and `value`. The key is the domain, without the wildcard. With `zone_ids`, the module has already written them."
  value = {
    for domain, record in local.validation_records : domain => {
      name  = record.resource_record_name
      type  = "CNAME"
      value = record.resource_record_value
    }
  }
}
