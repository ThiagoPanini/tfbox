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

# The module records no connection, so the flow log of each VPC is written here, apart from it. The first
# one goes to CloudWatch, with everything.
resource "aws_flow_log" "cloudwatch" {
  vpc_id               = module.vpc.vpc_id
  traffic_type         = "ALL"
  log_destination_type = "cloud-watch-logs"
  log_destination      = aws_cloudwatch_log_group.flow_log.arn
  iam_role_arn         = aws_iam_role.flow_log.arn

  tags = {
    Name = "${var.name_prefix}complete"
  }

  # AWS accepts a flow log whose role cannot write, and only says so in its status.
  depends_on = [aws_iam_role_policy.flow_log]
}

resource "aws_cloudwatch_log_group" "flow_log" {
  name              = "/aws/vpc/${var.name_prefix}complete"
  retention_in_days = 30
}

resource "aws_iam_role" "flow_log" {
  name                 = "${var.name_prefix}complete-flow-log"
  assume_role_policy   = data.aws_iam_policy_document.flow_log_trust.json
  permissions_boundary = var.permissions_boundary_arn
}

resource "aws_iam_role_policy" "flow_log" {
  name   = "${var.name_prefix}complete-flow-log"
  role   = aws_iam_role.flow_log.id
  policy = data.aws_iam_policy_document.flow_log.json
}

data "aws_iam_policy_document" "flow_log_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.current.partition}:ec2:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:vpc-flow-log/*"]
    }
  }
}

# Without logs:CreateLogGroup: a flow log that outlives its log group would create one that never expires.
data "aws_iam_policy_document" "flow_log" {
  statement {
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.flow_log.arn}:*"]
  }

  statement {
    actions   = ["logs:DescribeLogGroups", "logs:DescribeLogStreams"]
    resources = ["*"]
  }
}

# The second one goes to a bucket, with only what was refused.
resource "aws_flow_log" "s3" {
  vpc_id               = module.written_ranges.vpc_id
  traffic_type         = "REJECT"
  log_destination_type = "s3"
  log_destination      = "${aws_s3_bucket.flow_log.arn}/network"

  tags = {
    Name = "${var.name_prefix}written"
  }

  # Without a policy that lets the delivery in, AWS writes one of its own, in place of whatever is there.
  depends_on = [aws_s3_bucket_policy.flow_log]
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
