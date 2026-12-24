/**
 * Creates a Lambda function from a local directory of code, with its log group
 * and, optionally, a schedule that invokes it.
 *
 * Terraform packages the directory by itself, with no shell and no tool on the
 * machine. The package has what the directory has, so put the dependencies in it
 * beforehand, or deliver them in a layer. The function is only deployed again
 * when the content of the package differs from the code that is deployed. Every
 * file goes into the package readable and executable (mode 0755), whatever its
 * mode in the directory, so any machine builds the same package.
 *
 * The package is built during the plan, inside the `.terraform` directory. To
 * apply a saved plan on another machine, take `.terraform` along with the plan.
 *
 * The log group is `/aws/lambda/<name>`. If the function has already run without
 * this module, Lambda has created that log group: import it. The role needs
 * permission to write to it, but not to create it.
 */

data "archive_file" "package" {
  type             = "zip"
  source_dir       = var.source_dir
  excludes         = var.exclude_patterns
  output_file_mode = "0755"

  # Any project already ignores .terraform, even one with a local copy of this module.
  # Under path.root, functions of the same name, in two accounts or two regions, would
  # share the file. Terraform gives each call of a module from Git its own path.module.
  output_path = "${path.module}/.terraform/package/${var.name}.zip"
}

resource "aws_cloudwatch_log_group" "this" {
  name              = "/aws/lambda/${var.name}"
  retention_in_days = var.log_retention_in_days

  tags = var.tags
}

resource "aws_lambda_function" "this" {
  function_name = var.name
  description   = var.description
  role          = var.role_arn

  filename    = data.archive_file.package.output_path
  code_sha256 = data.archive_file.package.output_base64sha256

  runtime       = var.runtime
  handler       = var.handler
  architectures = var.architectures
  layers        = var.layers
  timeout       = var.timeout
  memory_size   = var.memory_size

  dynamic "environment" {
    for_each = length(var.environment_variables) == 0 ? [] : [true]

    content {
      variables = var.environment_variables
    }
  }

  tags = var.tags

  # A function that runs before its log group exists creates one that never expires.
  depends_on = [aws_cloudwatch_log_group.this]
}

resource "aws_cloudwatch_event_rule" "schedule" {
  count = var.schedule == null ? 0 : 1

  name                = "${var.name}-trigger"
  description         = "Invokes the Lambda function ${var.name}"
  schedule_expression = var.schedule.expression

  tags = var.tags
}

resource "aws_lambda_permission" "schedule" {
  count = var.schedule == null ? 0 : 1

  function_name = aws_lambda_function.this.function_name
  statement_id  = "AllowInvocationFromSchedule"
  action        = "lambda:InvokeFunction"
  principal     = "events.amazonaws.com"
  source_arn    = aws_cloudwatch_event_rule.schedule[0].arn
}

resource "aws_cloudwatch_event_target" "schedule" {
  count = var.schedule == null ? 0 : 1

  rule = aws_cloudwatch_event_rule.schedule[0].name
  arn  = aws_lambda_function.this.arn

  depends_on = [aws_lambda_permission.schedule]
}
