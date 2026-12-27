output "zone_id" {
  description = "Zone ID, for the records that other configurations write in the zone, such as those of an API or of a certificate."
  value       = aws_route53_zone.this.zone_id
}

output "arn" {
  description = "Zone ARN."
  value       = aws_route53_zone.this.arn
}

output "name" {
  description = "Zone name."
  value       = aws_route53_zone.this.name
}

output "name_servers" {
  description = "The four name servers of the zone, to which the registrar of the domain, or the zone of its parent domain, has to delegate it."
  value       = aws_route53_zone.this.name_servers
}
