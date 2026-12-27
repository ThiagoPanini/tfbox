locals {
  zones = slice(data.aws_availability_zones.available.names, 0, 2)
}

module "vpc" {
  source = "../../"

  name               = "${var.name_prefix}complete"
  cidr_block         = "10.0.0.0/16"
  availability_zones = local.zones

  # One NAT gateway for both zones, with an Elastic IP that the module allocates.
  nat_gateways = { (local.zones[0]) = {} }

  interface_endpoints = {
    secretsmanager = {}
    # A service whose name does not follow the usual one, in a single zone, to pay for one.
    notebook = {
      service_name       = "aws.sagemaker.${data.aws_region.current.region}.notebook"
      availability_zones = [local.zones[0]]
    }
  }

  # Every connection, in CloudWatch, with a log group and a role that the module creates.
  flow_log = {
    permissions_boundary_arn = var.permissions_boundary_arn
  }

  tags = {
    example = "complete"
  }
}

# A VPC too small to be divided, with a plan of addresses of its own, that goes out with an Elastic IP that
# already exists and has no free endpoint.
module "written_ranges" {
  source = "../../"

  name               = "${var.name_prefix}written"
  cidr_block         = "10.1.0.0/24"
  availability_zones = local.zones

  subnet_cidr_blocks = {
    public   = { (local.zones[0]) = "10.1.0.0/27", (local.zones[1]) = "10.1.0.32/27" }
    private  = { (local.zones[0]) = "10.1.0.64/27", (local.zones[1]) = "10.1.0.96/27" }
    isolated = { (local.zones[0]) = "10.1.0.128/28", (local.zones[1]) = "10.1.0.144/28" }
  }

  nat_gateways = { (local.zones[0]) = { elastic_ip = { allocation_id = aws_eip.nat.allocation_id } } }

  gateway_endpoints = {}

  # Only what was refused, in a folder of a bucket, at half the price. The name of the bucket comes from
  # its policy, so the flow log waits for it: without one that lets the delivery in, AWS writes its own, in
  # place of whatever is there. A depends_on on this block would also hold back the zones that the module reads.
  flow_log = {
    traffic_type = "REJECT"
    s3 = {
      bucket_arn = "arn:${data.aws_partition.current.partition}:s3:::${aws_s3_bucket_policy.flow_log.bucket}"
      prefix     = "network"
    }
  }
}

# Two zones that the account has without asking, leaving out the ones of us-east-1 and ca-central-1 that the
# VPC links of API Gateway or the VPC origins of CloudFront refuse. The module warns about those of other
# regions. Outside of an example, write the names: a new zone of the region would change the VPC.
data "aws_availability_zones" "available" {
  state            = "available"
  exclude_zone_ids = ["use1-az3", "cac1-az3", "cac1-az4"]

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

data "aws_region" "current" {}

# Stands for an address that a partner already knows.
resource "aws_eip" "nat" {
  domain = "vpc"

  tags = {
    Name = "${var.name_prefix}written-nat"
  }
}

resource "aws_s3_bucket" "flow_log" {
  bucket = "${var.name_prefix}written-flow-log"
}

resource "aws_s3_bucket_public_access_block" "flow_log" {
  bucket = aws_s3_bucket.flow_log.bucket

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# trivy:ignore:AWS-0132 -- the test role creates no KMS key, and the bucket only takes a flow log
resource "aws_s3_bucket_server_side_encryption_configuration" "flow_log" {
  bucket = aws_s3_bucket.flow_log.bucket

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_policy" "flow_log" {
  bucket = aws_s3_bucket.flow_log.bucket
  policy = data.aws_iam_policy_document.flow_log_bucket.json
}

# No narrower than this, or AWS changes the policy by itself. It lets the delivery write anywhere in the
# bucket, and not only in the folder of the flow log.
data "aws_iam_policy_document" "flow_log_bucket" {
  statement {
    sid       = "AWSLogDeliveryAclCheck"
    actions   = ["s3:GetBucketAcl"]
    resources = [aws_s3_bucket.flow_log.arn]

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
      values   = ["arn:${data.aws_partition.current.partition}:logs:*:${data.aws_caller_identity.current.account_id}:*"]
    }
  }

  statement {
    sid       = "AWSLogDeliveryWrite"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.flow_log.arn}/*"]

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
      values   = ["arn:${data.aws_partition.current.partition}:logs:*:${data.aws_caller_identity.current.account_id}:*"]
    }
  }
}
