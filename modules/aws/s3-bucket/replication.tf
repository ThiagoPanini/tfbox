resource "aws_s3_bucket_replication_configuration" "this" {
  count = var.replication == null ? 0 : 1

  bucket = aws_s3_bucket.this.bucket
  role   = var.replication.role_arn

  dynamic "rule" {
    for_each = var.replication.rules

    content {
      id     = rule.key
      status = "Enabled"
      # AWS asks for a different one in each rule, and the highest counts.
      priority = index(keys(var.replication.rules), rule.key)

      filter {
        prefix = rule.value.prefix
      }

      delete_marker_replication {
        status = rule.value.delete_markers ? "Enabled" : "Disabled"
      }

      dynamic "source_selection_criteria" {
        for_each = rule.value.kms_key_arn == null ? [] : [true]

        content {
          sse_kms_encrypted_objects {
            status = "Enabled"
          }
        }
      }

      destination {
        bucket        = rule.value.bucket_arn
        storage_class = rule.value.storage_class
        account       = rule.value.account_id

        dynamic "access_control_translation" {
          for_each = rule.value.account_id == null ? [] : [true]

          content {
            owner = "Destination"
          }
        }

        dynamic "encryption_configuration" {
          for_each = rule.value.kms_key_arn == null ? [] : [rule.value.kms_key_arn]

          content {
            replica_kms_key_id = encryption_configuration.value
          }
        }

        # AWS takes no other number of minutes, and no time control without the metrics.
        dynamic "replication_time" {
          for_each = rule.value.time_control ? [true] : []

          content {
            status = "Enabled"

            time {
              minutes = 15
            }
          }
        }

        dynamic "metrics" {
          for_each = rule.value.time_control ? [true] : []

          content {
            status = "Enabled"

            event_threshold {
              minutes = 15
            }
          }
        }
      }
    }
  }

  depends_on = [
    aws_s3_bucket_versioning.this,
    aws_s3_bucket_object_lock_configuration.this,
  ]
}
