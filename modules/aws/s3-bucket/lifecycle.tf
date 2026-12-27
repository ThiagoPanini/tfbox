locals {
  # Also without versioning, for the versions of a bucket that already had it.
  default_rule = var.versioning.noncurrent_retention_days > 0 || var.incomplete_upload_retention_days > 0
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  count = local.default_rule ? 1 : 0

  bucket = aws_s3_bucket.this.bucket

  dynamic "rule" {
    for_each = local.default_rule ? [true] : []

    content {
      id     = "defaults"
      status = "Enabled"

      filter {}

      dynamic "noncurrent_version_expiration" {
        for_each = var.versioning.noncurrent_retention_days > 0 ? [true] : []

        content {
          noncurrent_days = var.versioning.noncurrent_retention_days
        }
      }

      # A delete marker whose versions are all gone hides nothing, and slows down the listing.
      dynamic "expiration" {
        for_each = var.versioning.noncurrent_retention_days > 0 ? [true] : []

        content {
          expired_object_delete_marker = true
        }
      }

      dynamic "abort_incomplete_multipart_upload" {
        for_each = var.incomplete_upload_retention_days > 0 ? [true] : []

        content {
          days_after_initiation = var.incomplete_upload_retention_days
        }
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}
