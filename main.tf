/**
 * Creates an IAM role with its trust policy, creates its policies from a
 * directory of templates and attaches them, along with existing policies.
 *
 * The role has only the permissions it is given. Review the wildcards in the
 * templates, because scanners such as Trivy do not read these files.
 *
 * The templates belong to the caller, use the syntax of `templatefile` and are
 * rendered in memory, without writing any file. A template that refers to a
 * variable that was not given fails the plan. It may name the role itself,
 * through the `arn` output of this module.
 *
 * Destroying the role also detaches the policies attached to it outside of this
 * module.
 */

locals {
  # What for_each takes cannot be sensitive, and comparing policy_templates itself
  # with null would be, when a template variable is.
  directory = try(var.policy_templates.directory, null)
  templates = local.directory == null ? {} : {
    for file in fileset(local.directory, "*.{json,tpl}") :
    trimsuffix(trimsuffix(file, ".tpl"), ".json") => "${local.directory}/${file}"
  }
}

resource "aws_iam_role" "this" {
  name                  = var.name
  assume_role_policy    = var.trust_policy
  permissions_boundary  = var.permissions_boundary_arn
  force_detach_policies = true

  tags = var.tags
}

resource "aws_iam_policy" "this" {
  for_each = local.templates

  name   = "${var.name}-${each.key}"
  policy = templatefile(each.value, var.policy_templates.variables)

  tags = var.tags
}

resource "aws_iam_role_policy_attachment" "this" {
  for_each = local.templates

  role       = aws_iam_role.this.name
  policy_arn = aws_iam_policy.this[each.key].arn
}

resource "aws_iam_role_policy_attachment" "existing" {
  for_each = var.existing_policy_arns

  role       = aws_iam_role.this.name
  policy_arn = each.value
}
