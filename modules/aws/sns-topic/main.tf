/**
 * Creates a standard or FIFO SNS topic and, optionally, its subscriptions, its
 * access policy and its data protection policy.
 *
 * Messages are encrypted with the AWS managed key of SNS. AWS services that
 * publish to topics, such as CloudWatch, EventBridge and S3, cannot use that
 * key: for them, set `encryption` to a KMS key whose policy allows the service.
 * `encryption` also turns encryption off.
 *
 * The module does not open the subscribed endpoints to the topic. The policy
 * that lets it send to a queue, or invoke a function, belongs with them. A
 * subscription by email, or to an HTTP endpoint that does not confirm by itself,
 * only delivers after the recipient confirms it.
 *
 * SNS restricts two options. A FIFO topic only delivers to SQS queues. A data
 * protection policy requires a standard topic, and AWS refuses it in accounts
 * that did not use the feature before April 30, 2026.
 *
 * The access policy may name the topic it belongs to, through the `arn` output
 * of this module.
 */

locals {
  fifo_suffix = var.fifo == null ? "" : ".fifo"
}

resource "aws_sns_topic" "this" {
  name         = "${var.name}${local.fifo_suffix}"
  display_name = var.display_name

  fifo_topic                  = var.fifo != null
  content_based_deduplication = var.fifo == null ? null : var.fifo.content_based_deduplication

  kms_master_key_id = var.encryption.enabled ? coalesce(var.encryption.kms_key_id, "alias/aws/sns") : null

  tags = var.tags
}

# Not the policy argument of the topic, which would turn a policy that names the topic into a cycle.
resource "aws_sns_topic_policy" "this" {
  count = var.access_policy == null ? 0 : 1

  arn    = aws_sns_topic.this.arn
  policy = var.access_policy.file == null ? var.access_policy.json : file(var.access_policy.file)
}

resource "aws_sns_topic_data_protection_policy" "this" {
  count = var.data_protection_policy == null ? 0 : 1

  arn    = aws_sns_topic.this.arn
  policy = var.data_protection_policy.file == null ? var.data_protection_policy.json : file(var.data_protection_policy.file)
}

resource "aws_sns_topic_subscription" "this" {
  for_each = var.subscriptions

  topic_arn              = aws_sns_topic.this.arn
  protocol               = each.value.protocol
  endpoint               = each.value.endpoint
  endpoint_auto_confirms = each.value.endpoint_auto_confirms
  raw_message_delivery   = each.value.raw_message_delivery
}
