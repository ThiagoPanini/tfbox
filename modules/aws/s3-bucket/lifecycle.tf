locals {
  # A rule of the caller deletes old versions too, and has no attribute for the delete markers that they
  # leave behind.
  deletes_old_versions = var.versioning.noncurrent_retention_days > 0 || anytrue([
    for rule in var.lifecycle_rules : rule.enabled && rule.noncurrent_versions.expire_after_days != null
  ])

  # Also without versioning, for the versions of a bucket that already had it.
  default_rule = local.deletes_old_versions || var.incomplete_upload_retention_days > 0

  # How many conditions each rule has, where each tag is one. AWS takes a single condition alone in the
  # filter, and two or more only inside "and".
  rule_conditions = {
    for name, rule in var.lifecycle_rules : name => length(rule.tags) + length([
      for condition in [rule.prefix, rule.larger_than_bytes, rule.smaller_than_bytes] : condition if condition != null
    ])
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  count = length(var.lifecycle_rules) > 0 ? 1 : local.default_rule ? 1 : 0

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
        for_each = local.deletes_old_versions ? [true] : []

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

  dynamic "rule" {
    for_each = var.lifecycle_rules

    content {
      id     = rule.key
      status = rule.value.enabled ? "Enabled" : "Disabled"

      # Always written, and empty in a rule for every object.
      filter {
        prefix                   = local.rule_conditions[rule.key] == 1 ? rule.value.prefix : null
        object_size_greater_than = local.rule_conditions[rule.key] == 1 ? rule.value.larger_than_bytes : null
        object_size_less_than    = local.rule_conditions[rule.key] == 1 ? rule.value.smaller_than_bytes : null

        dynamic "tag" {
          for_each = local.rule_conditions[rule.key] == 1 ? rule.value.tags : {}

          content {
            key   = tag.key
            value = tag.value
          }
        }

        dynamic "and" {
          for_each = local.rule_conditions[rule.key] > 1 ? [rule.value] : []

          content {
            prefix = and.value.prefix
            # The provider refuses an empty map.
            tags                     = length(and.value.tags) > 0 ? and.value.tags : null
            object_size_greater_than = and.value.larger_than_bytes
            object_size_less_than    = and.value.smaller_than_bytes
          }
        }
      }

      dynamic "transition" {
        for_each = rule.value.transitions

        content {
          storage_class = transition.key
          days          = transition.value
        }
      }

      dynamic "expiration" {
        for_each = rule.value.expire_after_days == null ? [] : [rule.value.expire_after_days]

        content {
          days = expiration.value
        }
      }

      dynamic "noncurrent_version_transition" {
        for_each = rule.value.noncurrent_versions.transitions

        content {
          storage_class   = noncurrent_version_transition.key
          noncurrent_days = noncurrent_version_transition.value
        }
      }

      dynamic "noncurrent_version_expiration" {
        for_each = rule.value.noncurrent_versions.expire_after_days == null ? [] : [rule.value.noncurrent_versions]

        content {
          noncurrent_days           = noncurrent_version_expiration.value.expire_after_days
          newer_noncurrent_versions = noncurrent_version_expiration.value.keep_newest
        }
      }
    }
  }

  depends_on = [aws_s3_bucket_versioning.this]
}
