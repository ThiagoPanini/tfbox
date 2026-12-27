output "dns_name" {
  description = "Domain name that CloudFront gave to the distribution."
  value       = module.site.dns_name
}

output "id" {
  description = "Distribution ID, which a pipeline needs to clear the cache."
  value       = module.site.id
}

output "access_log_group_name" {
  description = "Name of the log group of the access log, in us-east-1."
  value       = module.site.access_log_group_name
}
