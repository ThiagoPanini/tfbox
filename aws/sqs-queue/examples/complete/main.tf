# trivy:ignore:AWS-0135 -- a customer managed key would have to exist in the account beforehand
module "queue" {
  source = "../../"

  name = "${var.name_prefix}complete"

  visibility_timeout_seconds = 60
  message_retention_seconds  = 345600
  delay_seconds              = 5
  max_message_size           = 1048576
  receive_wait_time_seconds  = 20

  fifo = {
    content_based_deduplication = true
    deduplication_scope         = "messageGroup"
    throughput_limit            = "perMessageGroupId"
  }

  encryption = {
    kms_key_id                        = "alias/aws/sqs"
    kms_data_key_reuse_period_seconds = 3600
  }

  access_policy = {
    json = data.aws_iam_policy_document.tls_only.json
  }

  dead_letter_queue = {
    max_receive_count         = 3
    message_retention_seconds = 1209600
  }

  tags = {
    example = "complete"
  }
}

data "aws_iam_policy_document" "tls_only" {
  statement {
    effect    = "Deny"
    actions   = ["sqs:*"]
    resources = [module.queue.arn]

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
