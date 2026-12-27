locals {
  function_notifications = { for name, notification in var.notifications : name => notification if notification.lambda != null }
}

resource "aws_lambda_permission" "notification" {
  for_each = { for name, notification in local.function_notifications : name => notification if notification.lambda_permission }

  # The ID takes no dots, which the name of a bucket may have.
  statement_id = "${replace(var.name, ".", "_")}-${each.key}"

  # The ARN of an alias goes in two parts: in one piece, the permission would be replaced in every apply.
  function_name = join(":", slice(split(":", each.value.lambda.arn), 0, 7))
  qualifier     = try(split(":", each.value.lambda.arn)[7], null)

  action    = "lambda:InvokeFunction"
  principal = "s3.amazonaws.com"

  # The ARN of a bucket has no account, and somebody else could take the name after the bucket is gone.
  source_arn     = aws_s3_bucket.this.arn
  source_account = split(":", each.value.lambda.arn)[4]
}

resource "aws_s3_bucket_notification" "this" {
  count = var.eventbridge || length(var.notifications) > 0 ? 1 : 0

  bucket      = aws_s3_bucket.this.bucket
  eventbridge = var.eventbridge

  dynamic "lambda_function" {
    for_each = local.function_notifications

    content {
      id                  = lambda_function.key
      lambda_function_arn = lambda_function.value.lambda.arn
      events              = lambda_function.value.events
      filter_prefix       = lambda_function.value.prefix
      filter_suffix       = lambda_function.value.suffix
    }
  }

  dynamic "queue" {
    for_each = { for name, notification in var.notifications : name => notification if notification.queue != null }

    content {
      id            = queue.key
      queue_arn     = queue.value.queue.arn
      events        = queue.value.events
      filter_prefix = queue.value.prefix
      filter_suffix = queue.value.suffix
    }
  }

  dynamic "topic" {
    for_each = { for name, notification in var.notifications : name => notification if notification.topic != null }

    content {
      id            = topic.key
      topic_arn     = topic.value.topic.arn
      events        = topic.value.events
      filter_prefix = topic.value.prefix
      filter_suffix = topic.value.suffix
    }
  }

  # S3 checks that it may call a function when the notification is written.
  depends_on = [aws_lambda_permission.notification]
}
