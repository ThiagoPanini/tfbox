module "queue" {
  source = "../../"

  name              = "${var.name_prefix}complete"
  dead_letter_queue = { message_retention_seconds = 86400 }
  tags              = { example = "complete" }
}
