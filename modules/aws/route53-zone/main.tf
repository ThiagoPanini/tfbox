/**
 * Creates the public Route 53 zone of a domain, or of a subdomain, with the records of the
 * domain and, optionally, the log of the DNS queries that it receives.
 *
 * Delegating the domain to the zone is a manual step, done once for each zone: copy the name
 * servers of the output `name_servers` to the registrar of the domain or, for a subdomain, to
 * an NS record in the DNS of the parent domain. Nothing on the internet asks the zone before
 * that. When the parent domain is a zone of this module, an item of its `records` delegates
 * the subdomain, with no manual step, as `examples/complete` does.
 *
 * Terraform refuses to destroy the zone: a zone created again gets other name servers, and
 * the domain may stop answering for up to 48 hours. The refusal covers changing `name` or
 * `delegation_set_id`, which would create another zone, running `terraform destroy` and
 * removing one item from the `for_each` of the `module` block. It does not cover removing the
 * whole block from the code, which is how to delete a zone on purpose: its records and its log
 * go with it. To delete one zone of a `for_each`, first move it, with a `moved` block, to a
 * `module` block of its own, apply, and then remove that block. AWS still refuses to delete a
 * zone that has records created outside this call, and by then Terraform has already deleted
 * the records of the call. With `force_destroy`, applied before the block is removed, those
 * other records are deleted too, and the zone with them.
 *
 * Each item of `records` is one record, with its full name, such as `www.example.com`, or the
 * name of the zone for its root. All the values of one name and type go in the same item: all
 * the texts of a name, for instance, in one `TXT` item. The key of an item is yours and only
 * identifies it. Renaming it deletes the record and creates it again, unless a `moved` block
 * takes the old key to the new one:
 *
 * ```hcl
 * moved {
 *   from = module.zone.aws_route53_record.this["www"]
 *   to   = module.zone.aws_route53_record.this["website"]
 * }
 * ```
 *
 * What the provider takes and would leave wrong, or what AWS would only refuse halfway through
 * the apply, stops the plan: a name of another domain, `@` for the root, two items for one name
 * and type, a CNAME at the root or an IPv6 address in an A record. A value that is only known at
 * the apply is checked there.
 *
 * For the applications behind a load balancer, one wildcard record, such as
 * `*.apps.example.com`, as an alias to the load balancer, serves them all. A new application
 * only declares its address in the `ecs-service` module, and the zone does not change. The
 * wildcard stops answering for a name as soon as the name has a record of its own, of any
 * type: a TXT record on `orders.apps.example.com` turns the wildcard off there. An
 * application with a destination of its own, such as an API or a CDN, writes its record in
 * its own configuration, with the output `zone_id`.
 *
 * The module creates no CAA record on its own: a subdomain takes the CAA of its domain, and
 * one that only allowed Amazon would keep every other certificate authority out. To have one,
 * add an item of type `CAA` with a value such as `0 issue "amazon.com"`, quotes included.
 *
 * AWS charges US$ 0.50 a month for each of the first 25 zones of an account, and does not
 * prorate: the month in which a zone is created is charged whole, unless the zone is deleted
 * within 12 hours. Queries are charged too, except those to an alias of an AWS resource, such
 * as a load balancer or a CloudFront distribution. With `query_log`, CloudWatch Logs also
 * charges for what it receives and keeps.
 *
 * Certificates, CDN, WAF and redirects are not DNS: the module does none of them.
 */

resource "aws_route53_zone" "this" {
  name              = var.name
  comment           = var.comment
  delegation_set_id = var.delegation_set_id
  force_destroy     = var.force_destroy

  # Sent even when false: the provider leaves it on in a zone that has it when the argument is out.
  enable_accelerated_recovery = var.accelerated_recovery

  tags = var.tags

  lifecycle {
    # A zone created again gets other name servers, and the domain stays out until whoever
    # delegates to it is told. Terraform takes no variable here.
    prevent_destroy = true
  }
}

resource "aws_route53_record" "this" {
  for_each = var.records

  zone_id = aws_route53_zone.this.zone_id
  name    = each.value.name
  type    = each.value.type

  # AWS refuses a TTL in an alias. It also refuses a record with values and no TTL, which the
  # provider accepts.
  ttl = each.value.alias == null ? coalesce(each.value.ttl, 300) : null

  # A TXT value over 255 characters goes as several strings, which whoever reads the record
  # joins. The provider only puts the quotes around the whole value.
  records = each.value.values == null ? null : [
    for value in each.value.values : each.value.type == "TXT" ? join("\" \"", regexall(".{1,255}", value)) : value
  ]

  dynamic "alias" {
    for_each = each.value.alias == null ? [] : [each.value.alias]

    content {
      name                   = alias.value.dns_name
      zone_id                = alias.value.zone_id
      evaluate_target_health = alias.value.evaluate_target_health
    }
  }
}
