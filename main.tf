/**
 * Creates a private S3 bucket. With nothing but a name, its objects are encrypted, travel only over
 * HTTPS and can be brought back for 35 days after they are deleted or overwritten.
 *
 * No option opens the bucket to the public: public access is blocked, ACLs are off and every object
 * belongs to the account of the bucket. IAM policies and `access_policies`, which adds up documents
 * of several owners, say who reads and writes in it, and `log_delivery` says which AWS services write
 * their logs in it. To publish objects, put a CloudFront distribution in front of the bucket.
 *
 * An old version costs as much as an object, and so do the parts of an upload that did not finish,
 * which no listing shows. A lifecycle rule of the module, `defaults`, deletes the old versions after
 * 35 days, with the delete markers that have no version left behind them, and those parts after 7.
 * Where objects change often, such as in a site published many times a day, a shorter
 * `versioning.noncurrent_retention_days` keeps the bill down. In a bucket that only takes logs, turn
 * versioning off. `lifecycle_rules` adds the rules of the caller, which delete objects or move them to a
 * cheaper storage class. Each one has to say which objects it takes, and what AWS would refuse in
 * its classes and days already stops the plan.
 *
 * A bucket and what uses it often name each other. `name`, `arn` and `bucket_regional_domain_name`
 * are known before the policy of the bucket is written, so a distribution can take them while the
 * bucket takes the policy of the distribution, in the same apply:
 *
 * ```hcl
 * module "site" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/s3-bucket/vX.Y.Z"
 *
 *   name            = "site-123456789012-us-east-1-an"
 *   access_policies = { cdn = { json = data.aws_iam_policy_document.cdn.json } }
 * }
 *
 * data "aws_iam_policy_document" "cdn" {
 *   statement {
 *     sid       = "Cdn"
 *     actions   = ["s3:GetObject"]
 *     resources = ["${module.site.arn}/*"]
 *
 *     principals {
 *       type        = "Service"
 *       identifiers = ["cloudfront.amazonaws.com"]
 *     }
 *
 *     condition {
 *       test     = "StringEquals"
 *       variable = "aws:SourceArn"
 *       values   = [aws_cloudfront_distribution.site.arn]
 *     }
 *   }
 * }
 * ```
 *
 * The distribution takes `module.site.bucket_regional_domain_name` in its origin. Give each value on
 * its own, and not the whole module, which would wait for the policy and close a cycle. What writes
 * in the bucket as soon as it exists, such as the log of a load balancer, takes `ready` instead, which
 * does wait.
 *
 * `notifications` tells a function, a queue or a topic about each new object, or about any other event,
 * and writes the permission of the function. `eventbridge` sends every event to EventBridge, where each
 * team writes its own rules.
 *
 * AWS refuses to delete a bucket with objects, and a new `name` deletes the old bucket too. The objects
 * stay, and so does the block of public access, but by then Terraform has already deleted the policy,
 * the lifecycle rules and the versioning of the bucket. Undo the change and apply again to bring them
 * back. To delete the bucket with everything in it, first apply `force_destroy = true`.
 *
 * `object_lock` protects the objects even from who can delete them, and `replication` keeps a copy in
 * another bucket, which may be in another region or account. A lock cannot be turned off, and AWS keeps
 * a bucket until its last locked object is free, so try it first in a bucket that you can leave behind.
 *
 * To manage a bucket that already exists, import it, and only it, as `aws_s3_bucket.this`. The next
 * apply writes over its tags, its policy, its lifecycle rules and its encryption, so bring what you
 * need of them to the call first. The rule `defaults` is also for what is already there: it deletes
 * every version that was replaced more than 35 days ago. Set both periods to 0 to keep everything. The
 * module only turns off the versioning that it turned on, so to stop the versions of that bucket, leave
 * `versioning.enabled` out in the first apply and set it to false in the next.
 * AWS refuses to turn ACLs off while the ACL of the bucket gives access to another account.
 *
 * What the module does not have, such as an inventory, is turned on outside it, with the `name` of the
 * bucket. A bucket has a single policy, a single set of lifecycle rules and a single configuration of
 * most of its options, so a resource outside the module must not repeat one that the module writes.
 */

resource "aws_s3_bucket" "this" {
  bucket = var.name

  # A name written in the format of the namespace of the account is only accepted in it. The module
  # does not build the name: with the account and the region from data sources, a depends_on in the
  # module block would leave the name unknown in the plan, and Terraform would replace the bucket.
  bucket_namespace = can(regex(local.account_namespace_format, var.name)) ? "account-regional" : null

  force_destroy = var.force_destroy

  tags = var.tags
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket = aws_s3_bucket.this.bucket

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true

  # AWS refuses to delete a bucket with objects, and only after Terraform has deleted what is around it.
  skip_destroy = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  bucket = aws_s3_bucket.this.bucket

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# The three arguments are always written. The provider plans no change for a Bucket Key or for blocked
# types that are left out, and Trivy reports AWS-0132 when the argument of the key is not there, but
# not when it is null, which is a choice of the caller.
resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.bucket

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = var.encryption.kms_key_arn == null ? "AES256" : "aws:kms"
      kms_master_key_id = var.encryption.kms_key_arn
    }

    bucket_key_enabled       = var.encryption.kms_key_arn != null && var.encryption.bucket_key
    blocked_encryption_types = ["SSE-C"]
  }
}

# Without versioning there is no resource, and not one with the status Disabled, which the provider
# refuses in a bucket that had versioning. Deleting the resource suspends it.
resource "aws_s3_bucket_versioning" "this" {
  count = var.versioning.enabled ? 1 : 0

  bucket = aws_s3_bucket.this.bucket

  versioning_configuration {
    status = "Enabled"
  }
}

# This alone turns the lock on. The argument object_lock_enabled of the bucket is never written, not
# even as false: AWS does not turn a lock off, so Terraform would replace the bucket.
resource "aws_s3_bucket_object_lock_configuration" "this" {
  count = var.object_lock == null ? 0 : 1

  bucket = aws_s3_bucket.this.bucket

  dynamic "rule" {
    for_each = var.object_lock.days == null && var.object_lock.years == null ? [] : [var.object_lock]

    content {
      default_retention {
        mode  = rule.value.mode
        days  = rule.value.days
        years = rule.value.years
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}

resource "aws_s3_bucket_cors_configuration" "this" {
  count = length(var.cors_rules) > 0 ? 1 : 0

  bucket = aws_s3_bucket.this.bucket

  dynamic "cors_rule" {
    for_each = var.cors_rules

    content {
      id              = cors_rule.key
      allowed_origins = cors_rule.value.allowed_origins
      allowed_methods = cors_rule.value.allowed_methods
      allowed_headers = cors_rule.value.allowed_headers
      expose_headers  = cors_rule.value.expose_headers
      max_age_seconds = cors_rule.value.max_age_seconds
    }
  }
}

resource "aws_s3_bucket_logging" "this" {
  count = var.logs == null ? 0 : 1

  bucket        = aws_s3_bucket.this.bucket
  target_bucket = var.logs.bucket
  target_prefix = var.logs.prefix == null ? "${var.name}/" : var.logs.prefix
}

resource "aws_s3_bucket_accelerate_configuration" "this" {
  count = var.transfer_acceleration ? 1 : 0

  bucket = aws_s3_bucket.this.bucket
  status = "Enabled"
}

resource "aws_s3_bucket_metric" "this" {
  for_each = var.request_metrics

  bucket = aws_s3_bucket.this.bucket
  name   = each.key

  # The provider refuses a filter with nothing in it, and an empty map of tags.
  dynamic "filter" {
    for_each = each.value.prefix == "" && length(each.value.tags) == 0 ? [] : [each.value]

    content {
      prefix = filter.value.prefix == "" ? null : filter.value.prefix
      tags   = length(filter.value.tags) == 0 ? null : filter.value.tags
    }
  }
}
