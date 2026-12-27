module "certificate" {
  source = "../../"

  domain_name = "${var.name_prefix}basic.${var.zone_name}"
  zone_ids    = { (var.zone_name) = data.aws_route53_zone.this.zone_id }
}

data "aws_route53_zone" "this" {
  name = var.zone_name
}
