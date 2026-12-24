output "name" {
  description = "Role name."
  value       = aws_iam_role.this.name
}

output "arn" {
  description = "Role ARN."
  value       = aws_iam_role.this.arn
}

output "policy_arns" {
  description = "ARNs of the policies created from the templates, by template name."
  value       = { for template, policy in aws_iam_policy.this : template => policy.arn }
}
