/**
 * Creates an SQS queue and, optionally, its dead-letter queue.
 *
 * Messages are encrypted with the key managed by SQS.
 */

resource "aws_sqs_queue" "this" {
  name                    = var.name
  sqs_managed_sse_enabled = true
  tags                    = var.tags
  region                  = var.region
}

resource "aws_sqs_queue" "dead_letter" {
  count = var.dead_letter_queue == null ? 0 : 1

  name                      = "${var.name}-dlq"
  message_retention_seconds = var.dead_letter_queue.message_retention_seconds
  sqs_managed_sse_enabled   = true
  tags                      = var.tags
}
