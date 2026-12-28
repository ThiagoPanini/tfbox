module "web_acl" {
  source = "../../"

  name  = "${var.name_prefix}basic"
  scope = "REGIONAL"
}
