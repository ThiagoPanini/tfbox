module "certificate" {
  source = "../../"

  domain_name = "${var.name_prefix}complete.${var.zone_name}"
  subject_alternative_names = [
    "*.${var.name_prefix}complete.${var.zone_name}",
    "${var.name_prefix}other.${var.zone_name}",
  ]
  zone_ids = { (var.zone_name) = data.aws_route53_zone.this.zone_id }

  key_algorithm    = "EC_secp384r1"
  issuance_timeout = "45m"

  tags = {
    example = "complete"
  }
}

data "aws_route53_zone" "this" {
  name = var.zone_name
}
