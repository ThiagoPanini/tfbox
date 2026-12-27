output "dns_name" {
  description = "Domain name that CloudFront gave to the distribution."
  value       = module.site.dns_name
}

output "id" {
  description = "Distribution ID, which a pipeline needs to clear the cache."
  value       = module.site.id
}
