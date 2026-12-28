module "secret" {
  source = "../../"

  name        = "${var.name_prefix}complete"
  description = "Keys of the orders service."

  keys = {
    SESSION_SECRET = { generated = {} }
    SIGNING_KEY    = { generated = { length = 64, special_characters = "-_" } }
    WEBHOOK_TOKEN  = { given = { version = random_id.webhook.id } }
    EMAIL_API_KEY  = {}
  }

  values = {
    WEBHOOK_TOKEN = random_id.webhook.hex
  }

  recovery_window_in_days = 7

  access_policy = {
    json = data.aws_iam_policy_document.rotation.json
  }

  rotation = {
    lambda              = aws_lambda_alias.rotation
    schedule_expression = "rate(7 days)"
    duration            = "3h"
  }

  tags = {
    example = "complete"
  }
}

# A replica is only for a secret whose keys are all written outside. Being another secret, it also takes
# the other choice of what the first one already uses: its deletion at once, its policy from a file and
# its keys replaced on a cron schedule, and at once. It also names the key of AWS. The API reference says
# that DescribeSecret leaves that key out, which would leave the second plan with a change: only a real
# apply tells whether it does so for a key that was named.
module "replicated" {
  source = "../../"

  name = "${var.name_prefix}complete-replicated"

  keys = {
    MAPS_API_KEY = {}
  }

  replicas = {
    us-east-2 = {}
  }

  encryption = {
    kms_key_arn = "alias/aws/secretsmanager"
  }

  recovery_window_in_days = 0

  access_policy = {
    file = "${path.module}/access-policy.json"
  }

  rotation = {
    lambda              = aws_lambda_alias.rotation
    schedule_expression = "cron(0 8 1 * ? *)"
    rotate_immediately  = true
  }
}

# Stays in the state, as any value that a resource creates.
resource "random_id" "webhook" {
  byte_length = 16
}

# Reads each key back as a task of ECS does: in the version that its reference has.
ephemeral "aws_secretsmanager_secret_version" "written" {
  for_each = module.secret.version_ids

  secret_id  = module.secret.arn
  version_id = each.value

  # Last, after all that the module does, which also gives AWS a moment to show what was just written.
  depends_on = [module.secret]

  lifecycle {
    postcondition {
      condition = (
        { for key, value in jsondecode(self.secret_string) : key => length(value) } ==
        { (each.key) = { SESSION_SECRET = 32, SIGNING_KEY = 64, WEBHOOK_TOKEN = 32 }[each.key] }
      )
      error_message = "The version of ${each.key} must have this key alone, with the length that was asked for."
    }
  }
}

# The function that replaces EMAIL_API_KEY, with an access that comes from the policy of the secret.

data "aws_iam_policy_document" "rotation" {
  statement {
    sid = "Rotation"
    actions = [
      "secretsmanager:DescribeSecret",
      "secretsmanager:GetSecretValue",
      "secretsmanager:PutSecretValue",
      "secretsmanager:UpdateSecretVersionStage",
    ]
    resources = [module.secret.arn]

    principals {
      type        = "AWS"
      identifiers = [aws_iam_role.rotation.arn]
    }
  }
}

data "archive_file" "rotation" {
  type             = "zip"
  source_dir       = "${path.module}/src"
  output_path      = "${path.module}/.terraform/rotation.zip"
  output_file_mode = "0644"
}

resource "aws_lambda_function" "rotation" {
  function_name    = "${var.name_prefix}complete"
  filename         = data.archive_file.rotation.output_path
  source_code_hash = data.archive_file.rotation.output_base64sha256
  runtime          = "python3.14"
  handler          = "main.handler"
  role             = aws_iam_role.rotation.arn
}

resource "aws_lambda_alias" "rotation" {
  name             = "live"
  function_name    = aws_lambda_function.rotation.function_name
  function_version = "$LATEST"
}

resource "aws_iam_role" "rotation" {
  name                 = "${var.name_prefix}complete-rotation"
  permissions_boundary = var.permissions_boundary_arn

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "lambda.amazonaws.com" }
    }]
  })
}
