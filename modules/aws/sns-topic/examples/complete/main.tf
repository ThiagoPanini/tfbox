# trivy:ignore:AWS-0136 -- a customer managed key would have to exist in the account beforehand
module "topic" {
  source = "../../"

  name         = "${var.name_prefix}complete"
  display_name = "Orders"

  fifo = {
    content_based_deduplication = true
  }

  encryption = {
    kms_key_id = "alias/aws/sns"
  }

  access_policy = {
    json = data.aws_iam_policy_document.tls_only.json
  }

  subscriptions = {
    billing = {
      protocol             = "sqs"
      endpoint             = aws_sqs_queue.billing.arn
      raw_message_delivery = true
    }
  }

  tags = {
    example = "complete"
  }
}

data "aws_iam_policy_document" "tls_only" {
  statement {
    effect    = "Deny"
    actions   = ["sns:Publish"]
    resources = [module.topic.arn]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_sqs_queue" "billing" {
  name                    = "${var.name_prefix}complete-billing.fifo"
  fifo_queue              = true
  sqs_managed_sse_enabled = true
  policy                  = data.aws_iam_policy_document.topic_delivery.json
}

data "aws_iam_policy_document" "topic_delivery" {
  statement {
    actions = ["sqs:SendMessage"]
    # Only the queue that carries the policy, whose own ARN would be a cycle here.
    resources = ["*"]

    principals {
      type        = "Service"
      identifiers = ["sns.amazonaws.com"]
    }

    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [module.topic.arn]
    }
  }
}
