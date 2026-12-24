/**
 * Creates a standard or FIFO SQS queue and, optionally, its dead-letter queue
 * and its access policy.
 *
 * Messages are encrypted with the key managed by SQS. Set `encryption` to use a
 * KMS key or to turn encryption off. The dead-letter queue is always encrypted
 * like the main queue.
 *
 * The dead-letter queue has the name and the type of the main queue
 * (`<name>-dlq`), takes from it every setting left out of `dead_letter_queue` and
 * accepts messages from no other queue. In a standard queue, a message expires
 * counting from when it was first sent, so keep messages longer in the
 * dead-letter queue than in the main one.
 *
 * The access policy may name the queue it belongs to, through the `arn` output
 * of this module.
 */

locals {
  fifo_suffix = var.fifo == null ? "" : ".fifo"

  # The provider refuses a KMS key next to any value of sqs_managed_sse_enabled, even false.
  sqs_managed_sse_enabled           = var.encryption.kms_key_id == null ? var.encryption.enabled : null
  kms_data_key_reuse_period_seconds = var.encryption.kms_key_id == null ? null : var.encryption.kms_data_key_reuse_period_seconds
}

resource "aws_sqs_queue" "this" {
  name = "${var.name}${local.fifo_suffix}"

  visibility_timeout_seconds = var.visibility_timeout_seconds
  message_retention_seconds  = var.message_retention_seconds
  delay_seconds              = var.delay_seconds
  max_message_size           = var.max_message_size
  receive_wait_time_seconds  = var.receive_wait_time_seconds

  fifo_queue                  = var.fifo != null
  content_based_deduplication = var.fifo == null ? null : var.fifo.content_based_deduplication
  deduplication_scope         = var.fifo == null ? null : var.fifo.deduplication_scope
  fifo_throughput_limit       = var.fifo == null ? null : var.fifo.throughput_limit

  sqs_managed_sse_enabled           = local.sqs_managed_sse_enabled
  kms_master_key_id                 = var.encryption.kms_key_id
  kms_data_key_reuse_period_seconds = local.kms_data_key_reuse_period_seconds

  tags = var.tags
}

resource "aws_sqs_queue" "dead_letter" {
  count = var.dead_letter_queue == null ? 0 : 1

  name = "${var.name}-dlq${local.fifo_suffix}"

  visibility_timeout_seconds = coalesce(var.dead_letter_queue.visibility_timeout_seconds, var.visibility_timeout_seconds)
  message_retention_seconds  = coalesce(var.dead_letter_queue.message_retention_seconds, var.message_retention_seconds)
  delay_seconds              = coalesce(var.dead_letter_queue.delay_seconds, var.delay_seconds)
  max_message_size           = coalesce(var.dead_letter_queue.max_message_size, var.max_message_size)
  receive_wait_time_seconds  = coalesce(var.dead_letter_queue.receive_wait_time_seconds, var.receive_wait_time_seconds)

  fifo_queue                  = var.fifo != null
  content_based_deduplication = var.fifo == null ? null : coalesce(var.dead_letter_queue.fifo, var.fifo).content_based_deduplication
  deduplication_scope         = var.fifo == null ? null : coalesce(var.dead_letter_queue.fifo, var.fifo).deduplication_scope
  fifo_throughput_limit       = var.fifo == null ? null : coalesce(var.dead_letter_queue.fifo, var.fifo).throughput_limit

  sqs_managed_sse_enabled           = local.sqs_managed_sse_enabled
  kms_master_key_id                 = var.encryption.kms_key_id
  kms_data_key_reuse_period_seconds = local.kms_data_key_reuse_period_seconds

  tags = var.tags
}

# Not the redrive_policy argument of the queue, which keeps its last value when it is removed.
resource "aws_sqs_queue_redrive_policy" "this" {
  count = var.dead_letter_queue == null ? 0 : 1

  queue_url = aws_sqs_queue.this.url
  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.dead_letter[0].arn
    maxReceiveCount     = var.dead_letter_queue.max_receive_count
  })
}

resource "aws_sqs_queue_redrive_allow_policy" "dead_letter" {
  count = var.dead_letter_queue == null ? 0 : 1

  queue_url = aws_sqs_queue.dead_letter[0].url
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.this.arn]
  })
}

# Not the policy argument of the queue, which would turn a policy that names the queue into a cycle.
resource "aws_sqs_queue_policy" "this" {
  count = var.access_policy == null ? 0 : 1

  queue_url = aws_sqs_queue.this.url
  policy    = var.access_policy.file == null ? var.access_policy.json : file(var.access_policy.file)
}
