# Only for one run: it proves that AWS takes the private connection as the module writes it.
data "aws_vpc" "default" {
  default = true
}

data "aws_availability_zones" "private_connection" {
  state = "available"
  # CloudFront has no private connection in this zone.
  exclude_zone_ids = ["cac1-az3"]

  # Local Zones and Wavelength Zones are the ones an account has to opt in to.
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "availability-zone-id"
    values = data.aws_availability_zones.private_connection.zone_ids
  }
}

resource "aws_security_group" "app" {
  name        = "${var.name_prefix}complete"
  description = "Load balancer of the complete example"
  vpc_id      = data.aws_vpc.default.id

  tags = { Name = "${var.name_prefix}complete" }
}

resource "aws_lb" "app" {
  name                       = "${var.name_prefix}complete"
  internal                   = true
  subnets                    = data.aws_subnets.default.ids
  security_groups            = [aws_security_group.app.id]
  drop_invalid_header_fields = true

  tags = { Name = "${var.name_prefix}complete" }
}

# trivy:ignore:AWS-0054 -- An HTTPS listener needs a certificate of the domain of the visitor, which no test has.
resource "aws_lb_listener" "app" {
  load_balancer_arn = aws_lb.app.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      status_code  = "200"
    }
  }

  tags = { Name = "${var.name_prefix}complete" }
}
