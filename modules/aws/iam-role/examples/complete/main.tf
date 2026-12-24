module "role" {
  source = "../../"

  name = "${var.name_prefix}complete"

  trust_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "lambda.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })

  policy_templates = {
    directory = "${path.module}/policies"
    variables = {
      role_arn  = module.role.arn
      topic_arn = "arn:aws:sns:ca-central-1:123456789012:orders"
    }
  }

  existing_policy_arns = {
    logs        = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
    read_orders = aws_iam_policy.read_orders.arn
  }

  permissions_boundary_arn = var.permissions_boundary_arn

  tags = {
    example = "complete"
  }
}

resource "aws_iam_policy" "read_orders" {
  name = "${var.name_prefix}read-orders"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["dynamodb:GetItem", "dynamodb:Query"]
      Resource = "arn:aws:dynamodb:ca-central-1:123456789012:table/orders"
    }]
  })
}
