# trivy:ignore:AWS-0054 -- plain HTTP is the only listener that works without a certificate
module "load_balancer" {
  source = "../../"

  name               = "${var.name_prefix}complete"
  type               = "application"
  subnet_ids         = data.aws_subnets.default.ids
  security_group_ids = [aws_security_group.load_balancer.id]

  http = {
    port              = 8080
    redirect_to_https = false
  }

  idle_timeout        = 120
  deletion_protection = false

  tags = {
    example = "complete"
  }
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
  name        = "${var.name_prefix}complete"
  description = "Load balancer ${var.name_prefix}complete"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}complete"
  }
}
