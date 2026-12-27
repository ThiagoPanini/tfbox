# The account of who applies, whose services write the logs by default. It only feeds the policy: a
# depends_on in the module block leaves it for the apply, and the name of the bucket must not wait.
data "aws_caller_identity" "current" {
  count = var.log_delivery == null ? 0 : var.log_delivery.account_ids == null ? 1 : 0
}

locals {
  log_sources = var.log_delivery == null ? toset([]) : var.log_delivery.sources
  log_account_ids = var.log_delivery == null ? [] : tolist(
    var.log_delivery.account_ids == null ? toset(data.aws_caller_identity.current[*].account_id) : var.log_delivery.account_ids
  )

  partition = split(":", aws_s3_bucket.this.arn)[1]

  # What the logs may come from: only the given accounts, in any region.
  log_delivery_arns = [for id in local.log_account_ids : "arn:${local.partition}:logs:*:${id}:*"]
  trail_arns        = [for id in local.log_account_ids : "arn:${local.partition}:cloudtrail:*:${id}:trail/*"]

  # Where a load balancer and a trail write, under any prefix.
  log_objects = [for id in local.log_account_ids : "${aws_s3_bucket.this.arn}/*AWSLogs/${id}/*"]

  # These services do not write themselves: CloudWatch Logs delivers for the three.
  delivered_by_cloudwatch = length(setintersection(local.log_sources, ["network_load_balancer", "cloudfront", "vpc_flow_logs"])) > 0

  # A list for each statement, empty when it is off: the statements do not have the same type.
  module_statements = flatten([
    [for on in [var.require_tls] : {
      Sid       = "RequireTls"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource  = [aws_s3_bucket.this.arn, "${aws_s3_bucket.this.arn}/*"]
      Condition = { Bool = { "aws:SecureTransport" = "false" } }
    } if on],

    # Each service that writes logs only writes the ones of the given accounts: without the condition,
    # anyone could point a log of their own account to this bucket.
    [for on in [contains(local.log_sources, "application_load_balancer")] : {
      Sid       = "ApplicationLoadBalancerLogs"
      Effect    = "Allow"
      Principal = { Service = "logdelivery.elasticloadbalancing.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = local.log_objects
      Condition = { ArnLike = { "aws:SourceArn" = [for id in local.log_account_ids : "arn:${local.partition}:elasticloadbalancing:*:${id}:loadbalancer/*"] } }
    } if on],
    [for on in [local.delivered_by_cloudwatch] : {
      Sid       = "LogDeliveryAcl"
      Effect    = "Allow"
      Principal = { Service = "delivery.logs.amazonaws.com" }
      Action    = "s3:GetBucketAcl"
      Resource  = aws_s3_bucket.this.arn
      Condition = {
        StringEquals = { "aws:SourceAccount" = local.log_account_ids }
        ArnLike      = { "aws:SourceArn" = local.log_delivery_arns }
      }
    } if on],
    # The whole bucket, and not a path: when the policy allows less than the log needs, AWS adds a
    # statement of its own to it, and the next apply would remove that statement and stop the log.
    [for on in [local.delivered_by_cloudwatch] : {
      Sid       = "LogDeliveryWrite"
      Effect    = "Allow"
      Principal = { Service = "delivery.logs.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = "${aws_s3_bucket.this.arn}/*"
      Condition = {
        StringEquals = { "aws:SourceAccount" = local.log_account_ids, "s3:x-amz-acl" = "bucket-owner-full-control" }
        ArnLike      = { "aws:SourceArn" = local.log_delivery_arns }
      }
    } if on],
    [for on in [contains(local.log_sources, "s3_server_access")] : {
      Sid       = "S3ServerAccessLogs"
      Effect    = "Allow"
      Principal = { Service = "logging.s3.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = "${aws_s3_bucket.this.arn}/*"
      Condition = { StringEquals = { "aws:SourceAccount" = local.log_account_ids } }
    } if on],
    [for on in [contains(local.log_sources, "cloudtrail")] : {
      Sid       = "CloudTrailAcl"
      Effect    = "Allow"
      Principal = { Service = "cloudtrail.amazonaws.com" }
      Action    = "s3:GetBucketAcl"
      Resource  = aws_s3_bucket.this.arn
      Condition = { ArnLike = { "aws:SourceArn" = local.trail_arns } }
    } if on],
    [for on in [contains(local.log_sources, "cloudtrail")] : {
      Sid       = "CloudTrailWrite"
      Effect    = "Allow"
      Principal = { Service = "cloudtrail.amazonaws.com" }
      Action    = "s3:PutObject"
      Resource  = local.log_objects
      Condition = {
        StringEquals = { "s3:x-amz-acl" = "bucket-owner-full-control" }
        ArnLike      = { "aws:SourceArn" = local.trail_arns }
      }
    } if on],
  ])

  # The statements of each document, where Statement may be a list or a single object. They are not
  # added up by aws_iam_policy_document, which drops in silence a condition whose value is a number:
  # a Deny with only that condition would refuse every request.
  document_statements = [
    for policy in var.access_policies : flatten([jsondecode(policy.file == null ? policy.json : file(policy.file)).Statement])
  ]

  policy = jsonencode({ Version = "2012-10-17", Statement = flatten([local.module_statements, local.document_statements]) })

  # Of the module and of each document, apart, so that a document that is only known at the apply does
  # not hide what the others repeat.
  policy_sids = [
    for statements in concat([local.module_statements], local.document_statements) : [for statement in statements : statement.Sid if try(length(statement.Sid) > 0, false)]
  ]
}

# Not the policy argument of the bucket, which would turn a policy that names the bucket into a cycle.
resource "aws_s3_bucket_policy" "this" {
  count = var.require_tls || var.log_delivery != null || length(var.access_policies) > 0 ? 1 : 0

  bucket = aws_s3_bucket.this.bucket
  policy = local.policy

  lifecycle {
    precondition {
      condition = !anytrue(flatten([
        for i, sids in local.policy_sids : [
          length(distinct(sids)) != length(sids),
          [for other in slice(local.policy_sids, 0, i) : anytrue([for sid in sids : contains(other, sid)])],
        ]
      ]))
      error_message = "access_policies must not repeat a Sid, not even one of the module, such as RequireTls. Each Sid must be the only one in the whole policy of the bucket."
    }

    precondition {
      condition     = length(local.policy) <= 20480
      error_message = "access_policies must leave the policy of the bucket with at most 20 KB, counting the statements of the module."
    }
  }

  # AWS checks a policy against the block of public access when it is written.
  depends_on = [aws_s3_bucket_public_access_block.this]
}
