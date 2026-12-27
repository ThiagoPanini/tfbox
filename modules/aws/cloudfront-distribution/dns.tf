locals {
  # One A record for each name, and one AAAA while the distribution answers on IPv6.
  records = {
    for pair in setproduct(local.hosts, var.ipv6 ? ["A", "AAAA"] : ["A"]) : "${pair[0]} ${pair[1]}" => { name = pair[0], type = pair[1] }
    if length(var.zone_ids) > 0
  }
  # Every zone that holds each name. The closest one, which answers for it, ends with all the others.
  zones = {
    for host in local.hosts : host => [for zone in keys(var.zone_ids) : zone if host == zone || endswith(host, ".${zone}")]
  }
}

resource "aws_route53_record" "this" {
  for_each = local.records

  zone_id = var.zone_ids[one([
    for zone in local.zones[each.value.name] : zone if alltrue([for other in local.zones[each.value.name] : endswith(zone, other)])
  ])]
  name = each.value.name
  type = each.value.type

  # AWS takes no health check of a distribution.
  alias {
    name                   = aws_cloudfront_distribution.this.domain_name
    zone_id                = aws_cloudfront_distribution.this.hosted_zone_id
    evaluate_target_health = false
  }
}
