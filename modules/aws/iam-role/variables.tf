variable "name" {
  description = "Role name. The name of every policy created from a template starts with it."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[0-9A-Za-z_+=,.@-]{1,64}$", var.name))
    error_message = "name must have from 1 to 64 letters, digits and _+=,.@- characters."
  }
}

variable "trust_policy" {
  description = "Trust policy: the JSON document that says who may assume the role. To keep it in a file, pass `file(\"$${path.module}/trust-policy.json\")`."
  type        = string
  nullable    = false

  validation {
    condition     = can(jsondecode(var.trust_policy).Statement)
    error_message = "trust_policy must be a JSON policy document with a Statement. To read it from a file, use file()."
  }

  validation {
    condition = alltrue([
      for statement in flatten([try(jsondecode(var.trust_policy).Statement, [])]) :
      statement.Effect != "Allow" || can(statement.Condition) ||
      !anytrue([for principal in flatten([try(statement.Principal.AWS, statement.Principal)]) : principal == "*"])
    ])
    error_message = "trust_policy must not allow any principal (\"*\") to assume the role without a Condition."
  }
}

variable "policy_templates" {
  description = <<-EOT
    Policies created from templates and attached to the role, or null to create none. Each `.json`, `.tpl` or `.json.tpl` file in the directory becomes a policy named `<role>-<file>`, without the extension.

    - `directory`: path of the directory, which should start with `$${path.module}`. A relative path starts where Terraform runs, never in this module. Subdirectories and files with other extensions are ignored.
    - `variables`: values of the variables of all templates. An IAM policy variable, such as `$${aws:username}`, is written `$$${aws:username}` in the template.
  EOT
  type = object({
    directory = string
    variables = optional(map(string), {})
  })
  default = null

  # fileset finds nothing, instead of failing, in a directory that does not exist.
  validation {
    condition     = var.policy_templates == null || length(fileset(var.policy_templates.directory, "*.{json,tpl}")) > 0
    error_message = "policy_templates.directory must be a directory with at least one .json or .tpl file. A relative path starts where Terraform runs: use $${path.module}."
  }
}

variable "existing_policy_arns" {
  description = "ARNs of existing policies to attach to the role, each under a key of your choice. Only the keys must be known before the apply, so a policy created in the same configuration is accepted."
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for arn in values(var.existing_policy_arns) : can(regex("^arn:[a-z-]+:iam::(aws|[0-9]{12}):policy/.+$", arn))])
    error_message = "existing_policy_arns must have only ARNs of IAM policies, such as arn:aws:iam::aws:policy/ReadOnlyAccess."
  }
}

variable "permissions_boundary_arn" {
  description = "ARN of the policy that limits the permissions the role can have, or null for no permissions boundary."
  type        = string
  default     = null

  # The provider takes an empty string for no boundary, and would create the role without one.
  validation {
    condition     = var.permissions_boundary_arn == null || can(regex("^arn:[a-z-]+:iam::(aws|[0-9]{12}):policy/.+$", var.permissions_boundary_arn))
    error_message = "permissions_boundary_arn must be the ARN of an IAM policy. For no permissions boundary, set it to null."
  }
}

variable "tags" {
  description = "Tags of the role and of the policies created from templates."
  type        = map(string)
  default     = {}
  nullable    = false
}
