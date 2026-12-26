module "load_balancer" {
  source = "../../"

  name       = "${var.name_prefix}complete"
  type       = "application"
  subnet_ids = data.aws_subnets.default.ids

  security_group = {
    vpc_id = data.aws_vpc.default.id

    ingress_rules = {
      https = {
        description = "HTTPS from the VPC"
        ip_protocol = "tcp"
        from_port   = 8443
        to_port     = 8443
        cidr_ipv4   = data.aws_vpc.default.cidr_block
      }
      http = {
        description = "HTTP from the VPC, which is only redirected"
        ip_protocol = "tcp"
        from_port   = 8080
        to_port     = 8080
        cidr_ipv4   = data.aws_vpc.default.cidr_block
      }
      # Shows a rule for IPv6. The load balancer itself only has IPv4 addresses.
      private_ipv6 = {
        description = "HTTPS from private IPv6 networks"
        ip_protocol = "tcp"
        from_port   = 8443
        to_port     = 8443
        cidr_ipv6   = "fd00::/8"
      }
    }

    egress_rules = {
      services = {
        description                  = "HTTP to the services"
        ip_protocol                  = "tcp"
        from_port                    = 8080
        to_port                      = 8080
        referenced_security_group_id = aws_security_group.services.id
      }
      # Shows a rule for a prefix list. The load balancer itself never connects to S3.
      s3 = {
        description    = "HTTPS to S3"
        ip_protocol    = "tcp"
        from_port      = 443
        to_port        = 443
        prefix_list_id = data.aws_prefix_list.s3.id
      }
    }
  }

  https = {
    certificate_arn = aws_iam_server_certificate.main.arn
    port            = 8443
  }

  http = { port = 8080 }

  idle_timeout        = 120
  deletion_protection = false

  tags = {
    Name    = "${var.name_prefix}complete"
    example = "complete"
  }
}

data "aws_region" "current" {}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

data "aws_prefix_list" "s3" {
  name = "com.amazonaws.${data.aws_region.current.region}.s3"
}

# For the services behind the load balancer. It has no rule of its own.
resource "aws_security_group" "services" {
  name        = "${var.name_prefix}complete-services"
  description = "Services behind the load balancer ${var.name_prefix}complete"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}complete-services"
  }
}

# A certificate that no client trusts, to need no domain. For real use, take one from ACM.
resource "aws_iam_server_certificate" "main" {
  name             = "${var.name_prefix}complete"
  certificate_body = tls_self_signed_cert.main.cert_pem
  # It stays in the state in clear, because this resource takes no write-only key.
  private_key = tls_private_key.main.private_key_pem
}

resource "tls_private_key" "main" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "main" {
  private_key_pem       = tls_private_key.main.private_key_pem
  dns_names             = ["orders.example.com"]
  validity_period_hours = 24
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth"]

  subject {
    common_name = "orders.example.com"
  }
}
