module "function" {
  source = "../../"

  name       = "${var.name_prefix}basic"
  source_dir = "${path.module}/src"
  runtime    = "python3.14"
  handler    = "main.handler"
  role_arn   = aws_iam_role.function.arn
}

resource "aws_iam_role" "function" {
  name                 = "${var.name_prefix}basic"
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

resource "aws_iam_role_policy_attachment" "logs" {
  role       = aws_iam_role.function.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}
