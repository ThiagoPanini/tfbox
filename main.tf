/**
 * Requests a public certificate from AWS Certificate Manager (ACM), proves that its
 * domains are yours and waits until AWS issues it. The certificate costs nothing.
 *
 * To issue it, AWS asks for one DNS record for each domain, which a domain shares with its
 * wildcard. The module writes each record in the Route 53 zone of the domain. A request
 * returns an ARN before the certificate is valid, so the output `arn` comes from the wait
 * and is only known after the issue: a load balancer, a service, an API or a distribution
 * that takes it never gets a certificate that is not ready. This is a certificate for
 * `example.com` and for every name one level below it, on a load balancer:
 *
 * ```hcl
 * module "certificate" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/acm-certificate/vX.Y.Z"
 *
 *   domain_name               = "example.com"
 *   subject_alternative_names = ["*.example.com"]
 *   zone_ids                  = { "example.com" = module.zone.zone_id }
 * }
 *
 * module "load_balancer" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/load-balancer/vX.Y.Z"
 *
 *   name               = "main"
 *   type               = "application"
 *   subnet_ids         = var.subnet_ids
 *   security_group_ids = var.security_group_ids
 *   https              = { certificate_arn = module.certificate.arn }
 * }
 * ```
 *
 * A certificate that several services share goes on the listener, as above. Only a service
 * with a domain that it does not cover brings another one, in
 * `load_balancer.rule.certificate` of the `ecs-service` module.
 *
 * The zone comes first. Create it, delegate the domain to it, by copying its name servers
 * to the registrar or to the DNS of the parent domain, and only then ask for the
 * certificate.
 *
 * When the certificate does not come, check:
 *
 * - The delegation: `dig <domain of the zone> ns +short` must show the name servers of the
 *   zone. Until it does, AWS does not find the record: the apply waits for
 *   `issuance_timeout` and fails, and the next one takes up the wait.
 * - CAA records: one on the domain, or on a parent of it, that does not allow Amazon makes
 *   AWS refuse the certificate. `dig <domain> caa +short`, for the domain and each parent,
 *   shows them, and a CAA record with `amazon.com` in the zone of the domain itself solves
 *   it.
 *
 * With a certificate that AWS refused, that expired or that was revoked, there is nothing
 * to wait for: every apply fails. Once the cause is gone, ask for another one, with the
 * name of your `module` block in the place of `<name>`:
 * `terraform apply -replace='module.<name>.aws_acm_certificate.this'`.
 *
 * AWS starts to renew the certificate 45 days before it expires. That takes something
 * using the certificate, and its records still in the zone. When a renewal fails, only the
 * AWS Health Dashboard shows it, unless a rule warns you. One rule covers every
 * certificate of the region, and its target is yours:
 *
 * ```hcl
 * resource "aws_cloudwatch_event_rule" "certificates" {
 *   name = "certificates"
 *
 *   event_pattern = jsonencode({
 *     source = ["aws.acm"]
 *     detail-type = [
 *       "ACM Certificate Renewal Action Required",
 *       "ACM Certificate Approaching Expiration",
 *       "ACM Certificate Expired",
 *     ]
 *   })
 * }
 * ```
 *
 * A topic of the `sns-topic` module as that target needs `encryption` with a KMS key of
 * yours, because AWS services cannot use the key that AWS manages for SNS.
 *
 * Changing a name or the key replaces the certificate. The new one is issued before the
 * old one is deleted, so whatever uses it keeps working, and the records of the domains
 * that stay are changed in place. There is one exception: a zone whose ID is only known in
 * the apply, such as one that a data source reads after another resource. Its record is
 * then recreated, and may be missing from the zone until the next apply.
 *
 * Replacing a certificate that another configuration uses takes three applies, and nothing
 * goes down. The first, here, creates the new one and fails to delete the old one, after
 * trying for 20 minutes. The second, in the other configuration, takes the new ARN. The
 * third, here again, deletes the old one. Do not remove the module while another
 * configuration uses the certificate: the records are deleted, the certificate is not, and
 * it stays in use with no way to be renewed.
 *
 * The same domain in two regions, such as the one of a load balancer and `us-east-1` for
 * CloudFront, takes two instances of the module:
 *
 * ```hcl
 * module "certificate" {
 *   source   = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/acm-certificate/vX.Y.Z"
 *   for_each = toset(["sa-east-1", "us-east-1"])
 *
 *   region      = each.key
 *   domain_name = "example.com"
 *   zone_ids    = { "example.com" = module.zone.zone_id }
 * }
 * ```
 *
 * The two share one record. Give `zone_ids` to every certificate of a domain, also in
 * other configurations: when one is removed and takes the record along, the next apply of
 * another writes it again.
 *
 * Do not add `depends_on` on the zone to the module: when the zone has an alias to
 * whatever uses the certificate, such as an API, that is a cycle. The ID in `zone_ids` is
 * enough to create the zone first.
 *
 * With the DNS outside Route 53, set `zone_ids = {}`: the module writes no record and waits
 * just the same. Either give `validation_records` to a resource of your DNS provider, with
 * `for_each`, so that one apply does it all, or copy the records by hand from the ACM
 * console while the apply waits, because outputs only show at its end.
 *
 * Every name of a public certificate stays for good in the Certificate Transparency logs,
 * which anyone can read. A wildcard keeps the name of each application out of them.
 */

locals {
  # Every zone that each domain is in. The closest one, which answers for it, ends with all the others.
  zones = {
    for domain in local.domains : domain => [
      for zone in keys(var.zone_ids) : zone if domain == zone || endswith(domain, ".${zone}")
    ]
  }
}

resource "aws_acm_certificate" "this" {
  region                    = var.region
  domain_name               = var.domain_name
  subject_alternative_names = var.subject_alternative_names
  validation_method         = "DNS"
  key_algorithm             = var.key_algorithm
  tags                      = var.tags

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_route53_record" "validation" {
  for_each = length(var.zone_ids) == 0 ? toset([]) : local.domains

  zone_id = var.zone_ids[one([
    for zone in local.zones[each.key] : zone if alltrue([for other in local.zones[each.key] : endswith(zone, other)])
  ])]
  name = local.validation_records[each.key].resource_record_name
  # Not the type that the certificate returns: the plan of a new certificate does not know it, and
  # the provider, up to 6.52, then recreates the record.
  type    = "CNAME"
  ttl     = 60
  records = [local.validation_records[each.key].resource_record_value]
  # Another certificate for the same domain, in any region, asks for this same record.
  allow_overwrite = true

  lifecycle {
    # A new certificate asks for the same record, but the plan does not know its name yet and would
    # replace it. When something after the certificate is created before it is destroyed, such as a
    # service behind a load balancer, so is the record: the new one is written over the old one, whose
    # deletion then leaves the zone without any.
    ignore_changes = [name]
  }
}

resource "aws_acm_certificate_validation" "this" {
  region                  = var.region
  certificate_arn         = aws_acm_certificate.this.arn
  validation_record_fqdns = length(var.zone_ids) == 0 ? null : [for record in aws_route53_record.validation : record.fqdn]

  timeouts {
    create = var.issuance_timeout
  }
}
