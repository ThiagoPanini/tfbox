module "cluster" {
  source = "../../"

  name = "${var.name_prefix}complete"

  container_insights = "enhanced"

  capacity_providers = ["FARGATE", "FARGATE_SPOT"]

  default_capacity_provider_strategy = [
    { capacity_provider = "FARGATE", base = 1, weight = 1 },
    { capacity_provider = "FARGATE_SPOT", weight = 3 },
  ]

  # A name that ends in ".internal" is one that no public domain takes.
  service_discovery = {
    name   = "${var.name_prefix}complete.internal"
    vpc_id = data.aws_vpc.default.id
  }

  # The test role only creates a namespace with a Name tag that has the prefix of the tests.
  tags = {
    Name    = "${var.name_prefix}complete"
    example = "complete"
  }
}

data "aws_vpc" "default" {
  default = true
}
