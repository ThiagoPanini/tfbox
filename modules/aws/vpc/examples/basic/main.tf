module "vpc" {
  source = "../../"

  name               = "${var.name_prefix}basic"
  cidr_block         = "10.0.0.0/16"
  availability_zones = slice(data.aws_availability_zones.available.names, 0, 2)
}

# Two zones that the account has without asking, leaving out the ones that the VPC links of API Gateway
# refuse. Outside of an example, write the names: a new zone of the region would change the VPC.
data "aws_availability_zones" "available" {
  state            = "available"
  exclude_zone_ids = ["use1-az3", "cac1-az3", "cac1-az4"]

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}
