# trivy:ignore:AWS-0054 -- plain HTTP is the only listener that works without a certificate
module "load_balancer" {
  source = "../../"

  name               = "${var.name_prefix}basic"
  type               = "application"
  subnet_ids         = data.aws_subnets.default.ids
  security_group_ids = [aws_security_group.load_balancer.id]

  http = { redirect_to_https = false }
}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# It lets nothing in or out. A load balancer with services needs a rule that lets the clients in.
resource "aws_security_group" "load_balancer" {
  name        = "${var.name_prefix}basic"
  description = "Load balancer ${var.name_prefix}basic"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}basic"
  }
}
