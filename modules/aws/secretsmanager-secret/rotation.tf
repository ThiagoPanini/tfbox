resource "aws_lambda_permission" "rotation" {
  count = var.rotation == null ? 0 : var.rotation.lambda_permission ? 1 : 0

  # The name of the secret may have more characters than a statement ID, and others.
  statement_id = "${substr(replace(var.name, "/[^0-9A-Za-z_-]/", "_"), 0, 82)}-${substr(sha256(var.name), 0, 8)}-rotation"
  # With the alias in one piece, the permission would be replaced in every apply.
  function_name = join(":", slice(split(":", var.rotation.lambda.arn), 0, 7))
  qualifier     = try(split(":", var.rotation.lambda.arn)[7], null)
  action        = "lambda:InvokeFunction"
  principal     = "secretsmanager.amazonaws.com"
  source_arn    = aws_secretsmanager_secret.this.arn
}

resource "aws_secretsmanager_secret_rotation" "this" {
  count = var.rotation == null ? 0 : 1

  secret_id           = aws_secretsmanager_secret.this.arn
  rotation_lambda_arn = var.rotation.lambda.arn
  rotate_immediately  = var.rotation.rotate_immediately

  rotation_rules {
    schedule_expression = var.rotation.schedule_expression
    duration            = var.rotation.duration
  }

  # Turning it on already invokes the function, which reads the secret and may take its access from the
  # policy, and a version written meanwhile makes AWS give up the rotation.
  depends_on = [
    aws_lambda_permission.rotation,
    aws_secretsmanager_secret_policy.this,
    aws_secretsmanager_secret_version.initial,
    aws_secretsmanager_secret_version.key,
  ]
}
