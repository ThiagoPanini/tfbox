resource "aws_wafv2_ip_set" "this" {
  for_each = local.ip_sets

  region             = local.region
  name               = "${var.name}-${each.key}"
  scope              = var.scope
  ip_address_version = each.value.family
  addresses          = each.value.addresses
  tags               = var.tags

  # A list that leaves the rules is only deleted after the web ACL stops using it: AWS refuses to delete it before.
  # Terraform takes the order from the state of the last apply, so this has to be here from the first one. Nothing
  # replaces a list without changing its name or its scope, which would collide with the old one.
  lifecycle {
    create_before_destroy = true
  }
}
