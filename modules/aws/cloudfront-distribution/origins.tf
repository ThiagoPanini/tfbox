locals {
  # What a VPC origin points to.
  vpc_origin_targets = {
    for key, origin in local.origins : key => {
      arn        = origin.load_balancer.arn
      http_port  = origin.protocol == "http" ? coalesce(origin.port, 80) : 80
      https_port = origin.protocol == "https" ? coalesce(origin.port, 443) : 443
      protocol   = "${origin.protocol}-only"
    } if origin.type == "load_balancer"
  }
  # AWS takes the name of a VPC origin only once. The hash gives one that points elsewhere a name of its own.
  vpc_origins = {
    for key, endpoint in local.vpc_origin_targets : key => merge(endpoint, { name = "${var.name}-${key}-${substr(sha256(jsonencode(endpoint)), 0, 4)}" })
  }
}

resource "aws_cloudfront_origin_access_control" "this" {
  for_each = { for key, origin in local.origins : key => origin if origin.type == "s3" }

  name                              = "${var.name}-${each.key}"
  description                       = "Reads the bucket of the origin ${each.key} for the distribution ${var.name}"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"

  lifecycle {
    create_before_destroy = true
  }
}

# AWS refuses to change a VPC origin while a distribution uses it, and the provider plans a change in place. So a
# change of its name, load balancer, ports or protocol creates another one, moves the distribution to it and only
# then deletes the old one.
resource "terraform_data" "vpc_origin" {
  for_each = local.vpc_origins

  input = each.value
}

resource "aws_cloudfront_vpc_origin" "this" {
  for_each = local.vpc_origins

  tags = var.tags

  vpc_origin_endpoint_config {
    name                   = each.value.name
    arn                    = each.value.arn
    http_port              = each.value.http_port
    https_port             = each.value.https_port
    origin_protocol_policy = each.value.protocol

    origin_ssl_protocols {
      items    = ["TLSv1.2"]
      quantity = 1
    }
  }

  # AWS says that it takes up to 15 minutes, which is all that the provider waits.
  timeouts {
    create = "30m"
  }

  lifecycle {
    create_before_destroy = true
    replace_triggered_by  = [terraform_data.vpc_origin[each.key]]
  }
}
