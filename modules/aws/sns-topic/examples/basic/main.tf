# trivy:ignore:AWS-0136 -- the module defaults to the key AWS manages, which needs no setup
module "topic" {
  source = "../../"

  name = "${var.name_prefix}basic"
}
