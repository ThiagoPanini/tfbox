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

    # Only TLS 1.3, for clients that all have it.
    ssl_policy = "ELBSecurityPolicy-TLS13-1-3-PQ-2025-09"
  }

  http = { port = 8080 }

  idle_timeout        = 120
  deletion_protection = false

  # An empty web ACL, to show the option. The requests still go through if AWS WAF is out of reach.
  web_acl = {
    arn       = aws_wafv2_web_acl.main.arn
    fail_open = true
  }

  logs = {
    bucket       = aws_s3_bucket.logs.bucket
    prefix       = "application"
    connection   = true
    health_check = true
  }

  tags = {
    Name    = "${var.name_prefix}complete"
    example = "complete"
  }

  # AWS tests that it can write to the bucket when it turns each log on.
  depends_on = [aws_s3_bucket_policy.logs]
}

module "network_load_balancer" {
  source = "../../"

  name       = "${var.name_prefix}network"
  type       = "network"
  subnet_ids = data.aws_subnets.default.ids
  cross_zone = false

  addresses = {
    for id, subnet in data.aws_subnet.default : id => {
      # The tenth from the end, because AWS keeps the first four addresses and the last one. It has
      # to be free, so in a subnet in use, choose it by hand.
      private_ipv4_address = cidrhost(subnet.cidr_block, -10)
    }
  }

  security_group = {
    vpc_id = data.aws_vpc.default.id

    ingress_rules = {
      tls = {
        description = "TLS from the VPC"
        ip_protocol = "tcp"
        from_port   = 443
        to_port     = 443
        cidr_ipv4   = data.aws_vpc.default.cidr_block
      }
    }
  }

  deletion_protection = false

  # Nothing is written until a service brings a TLS listener.
  logs = {
    bucket = aws_s3_bucket.logs.bucket
    prefix = "network"
  }

  tags = {
    Name    = "${var.name_prefix}network"
    example = "complete"
  }

  # The policy must be there when AWS turns the log on.
  depends_on = [aws_s3_bucket_policy.logs]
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

data "aws_subnet" "default" {
  for_each = toset(data.aws_subnets.default.ids)

  id = each.value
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

# Without rules, it lets everything through. For real use, take one from the `waf-web-acl` module.
resource "aws_wafv2_web_acl" "main" {
  name  = "${var.name_prefix}complete"
  scope = "REGIONAL"

  default_action {
    allow {}
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${var.name_prefix}complete"
    sampled_requests_enabled   = true
  }

  tags = {
    Name = "${var.name_prefix}complete"
  }
}

# A certificate that no client trusts, to need no domain. For real use, take one from the `acm-certificate` module.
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

resource "aws_s3_bucket" "logs" {
  bucket = "${var.name_prefix}complete-logs"
}

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket = aws_s3_bucket.logs.bucket

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# trivy:ignore:AWS-0132 -- an Application Load Balancer only accepts a bucket encrypted with SSE-S3
resource "aws_s3_bucket_server_side_encryption_configuration" "logs" {
  bucket = aws_s3_bucket.logs.bucket

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_policy" "logs" {
  bucket = aws_s3_bucket.logs.bucket
  policy = data.aws_iam_policy_document.logs.json
}

data "aws_iam_policy_document" "logs" {
  # For the Application Load Balancer.
  statement {
    actions = ["s3:PutObject"]
    # Only the load balancers of this account write under its ID.
    resources = ["${aws_s3_bucket.logs.arn}/application/AWSLogs/${data.aws_caller_identity.current.account_id}/*"]

    principals {
      type        = "Service"
      identifiers = ["logdelivery.elasticloadbalancing.amazonaws.com"]
    }
  }

  # The next two are for the Network Load Balancer, as AWS documents them.
  statement {
    sid       = "AWSLogDeliveryAclCheck"
    actions   = ["s3:GetBucketAcl"]
    resources = [aws_s3_bucket.logs.arn]

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:*"]
    }
  }

  statement {
    sid       = "AWSLogDeliveryWrite"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.logs.arn}/network/AWSLogs/${data.aws_caller_identity.current.account_id}/*"]

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "s3:x-amz-acl"
      values   = ["bucket-owner-full-control"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:aws:logs:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:*"]
    }
  }
}

data "aws_caller_identity" "current" {}
