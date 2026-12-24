/**
 * Creates an IAM role with its trust policy, creates its policies from a
 * directory of templates and attaches them, along with existing policies.
 *
 * The role has only the permissions it is given. A template that allows all the
 * actions of a service, or of every service, on every resource is refused: a
 * role that needs that much gets it from an existing policy, by ARN. Other
 * wildcards are accepted. Review them in the templates, because scanners such as
 * Trivy do not read these files.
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
  # What for_each takes cannot be sensitive. Comparing policy_templates itself with
  # null would be, and so are the rendered policies, when a template variable is.
  directory = try(var.policy_templates.directory, null)
  templates = local.directory == null ? {} : {
    for file in fileset(local.directory, "*.{json,tpl}") :
    trimsuffix(trimsuffix(file, ".tpl"), ".json") => "${local.directory}/${file}"
  }

  policies = { for name, path in local.templates : name => templatefile(path, var.policy_templates.variables) }

  # NotAction and NotResource leave out Action and Resource, and allow all but what they list.
  allows_too_much = {
    for name, policy in local.policies : name => anytrue([
      for statement in flatten([try(jsondecode(policy).Statement, [])]) :
      statement.Effect == "Allow" &&
      anytrue([for action in flatten([try(statement.Action, "*")]) : can(regex("^([^:]+:)?[*]$", action))]) &&
      contains(flatten([try(statement.Resource, "*")]), "*")
    ])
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
  policy = local.policies[each.key]

  tags = var.tags

  lifecycle {
    precondition {
      condition     = !local.allows_too_much[each.key]
      error_message = "The template \"${each.key}\" allows all the actions of a service, or of every service, on every resource. Narrow it, or attach a policy that allows it through existing_policy_arns."
    }
  }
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
