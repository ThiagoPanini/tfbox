# The zones of the examples end in .test, a domain that is reserved for tests and belongs to nobody.
locals {
  domain = "${var.name_prefix}basic.test"
}

module "zone" {
  source = "../../"

  name = local.domain

  records = {
    www = { name = "www.${local.domain}", type = "A", values = ["192.0.2.10"] }
  }
}
