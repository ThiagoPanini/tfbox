module "role" {
  source = "../../"

  name         = "${var.name_prefix}basic"
  trust_policy = file("${path.module}/trust-policy.json")

  policy_templates = {
    directory = "${path.module}/policies"
    variables = {
      table_arn = "arn:aws:dynamodb:ca-central-1:123456789012:table/orders"
    }
  }

  permissions_boundary_arn = var.permissions_boundary_arn
}
