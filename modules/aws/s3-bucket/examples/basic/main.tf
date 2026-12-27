data "aws_caller_identity" "current" {}

data "aws_region" "current" {}

module "bucket" {
  source = "../../"

  # Nobody outside this account can take a name that ends like this one.
  name = "${var.name_prefix}basic-${data.aws_caller_identity.current.account_id}-${data.aws_region.current.region}-an"
}
