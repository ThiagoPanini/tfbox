/**
 * Creates a Lambda function from a local directory of code or from a zip that is
 * ready, with its log group and, optionally, a schedule that invokes it and access
 * to a VPC.
 *
 * With `source_dir`, Terraform packages the directory by itself, with no shell and
 * no tool on the machine:
 *
 * ```hcl
 * source_dir = "${path.module}/src"
 * ```
 *
 * The package has what the directory has, so put the dependencies in it
 * beforehand, or deliver them in a layer. The function is only deployed again
 * when the content of the package differs from the code that is deployed. Every
 * file goes into the package readable and executable (mode 0755), whatever its
 * mode in the directory, so any machine builds the same package.
 *
 * The package is built during the plan, inside the `.terraform` directory. To
 * apply a saved plan on another machine, take `.terraform` along with the plan.
 *
 * With `package_file`, the module sends a zip as it is. It is for code that lives
 * in another repository, which builds and publishes its own package. Download the
 * version you want before the plan, such as from a release on GitHub:
 *
 * ```shell
 * gh release download v1.4.0 --repo example/orders --pattern orders.zip --dir packages --clobber
 * ```
 *
 * ```hcl
 * package_file = "${path.module}/packages/orders.zip"
 * ```
 *
 * Whoever builds the zip puts the code at its root, with the dependencies, and
 * lets everyone read its files. The module leaves nothing out of it, not even a
 * `.env` file. The function is deployed again when the hash of the zip differs from
 * the one of the code that is deployed, so another zip shows in the plan. So does
 * the same zip under another path, which only sends the same code again. To apply a
 * saved plan on another machine, take the zip along with the plan.
 *
 * The log group is `/aws/lambda/<name>`. If the function has already run without
 * this module, Lambda has created that log group: import it. The role needs
 * permission to write to it, but not to create it.
 *
 * With `vpc`, the function runs in a network of yours, to reach what only answers
 * there. It joins, leaves or changes a network without being recreated. The
 * module can create the security group of the function, with the egress rules you
 * give it, and returns its ID for the other side to let in:
 *
 * ```hcl
 * vpc = {
 *   subnet_ids = module.vpc.private_subnet_ids
 *   security_group = {
 *     vpc_id = module.vpc.vpc_id
 *     egress_rules = {
 *       database = { ip_protocol = "tcp", from_port = 5432, to_port = 5432, referenced_security_group_id = aws_security_group.database.id }
 *     }
 *   }
 * }
 * ```
 *
 * Here the security group of the database gets an ingress rule from the output
 * `security_group_id`. A function in a network loses its access to the internet,
 * and its role needs more permissions: read the description of `vpc` first.
 */

locals {
  # What the module creates the security group of the function from, or null when it creates none.
  own_security_group = var.vpc == null ? null : var.vpc.security_group

  default_exclude_patterns = [
    "**/.env*",
    "**/.git/**",
    "**/.gitignore",
    "**/.DS_Store",
    "**/Thumbs.db",
    "**/.idea/**",
    "**/.vscode/**",
    "**/__pycache__/**",
    "**/*.pyc",
    "**/*.pyo",
    "**/.pytest_cache/**",
  ]
}

data "archive_file" "package" {
  # It reads package_file because source_dir may only be known at the apply, when something else writes
  # the directory.
  count = var.package_file == null ? 1 : 0

  type             = "zip"
  source_dir       = var.source_dir
  excludes         = var.exclude_patterns == null ? local.default_exclude_patterns : var.exclude_patterns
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

  filename    = var.package_file == null ? data.archive_file.package[0].output_path : var.package_file
  code_sha256 = var.package_file == null ? data.archive_file.package[0].output_base64sha256 : filebase64sha256(var.package_file)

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

  dynamic "vpc_config" {
    for_each = var.vpc == null ? [] : [var.vpc]

    content {
      subnet_ids         = vpc_config.value.subnet_ids
      security_group_ids = concat(vpc_config.value.security_group_ids, aws_security_group.this[*].id)
    }
  }

  tags = var.tags

  # A function that runs before its log group exists creates one that never expires. And one that runs
  # before the rules of its security group reaches nothing.
  depends_on = [aws_cloudwatch_log_group.this, aws_vpc_security_group_egress_rule.this]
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

# replace_security_groups_on_destroy of the function stays off. It promises a faster destroy, but the
# reports in hashicorp/terraform-provider-aws#32130 show that it takes as long, and that the network
# interfaces of the function then stay in the account for good. Without it, the provider waits and
# deletes them along with the group.
resource "aws_security_group" "this" {
  count = local.own_security_group == null ? 0 : 1

  name = var.name
  # Fixed, because a new description recreates the group.
  description = "Lambda function of the same name"
  vpc_id      = local.own_security_group.vpc_id

  tags = var.tags

  # AWS only deletes a group that no network interface uses, so the function must leave it first.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_egress_rule" "this" {
  for_each = local.own_security_group == null ? {} : local.own_security_group.egress_rules

  security_group_id = aws_security_group.this[0].id
  description       = each.value.description

  ip_protocol = each.value.ip_protocol
  from_port   = each.value.from_port
  to_port     = each.value.to_port

  cidr_ipv4                    = each.value.cidr_ipv4
  cidr_ipv6                    = each.value.cidr_ipv6
  prefix_list_id               = each.value.prefix_list_id
  referenced_security_group_id = each.value.referenced_security_group_id

  # A group being replaced keeps its rules until the function leaves it.
  lifecycle {
    create_before_destroy = true
  }
}
