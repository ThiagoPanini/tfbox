module "api" {
  source = "../../"

  name = "${var.name_prefix}basic"

  integrations = {
    hello = { lambda = { arn = aws_lambda_function.hello.arn } }
  }

  # Only requests signed by who is allowed to invoke the route get in, so the example opens nothing.
  routes = {
    "GET /hello" = { integration = "hello", authorization = "iam" }
  }

  tags = {
    Name = "${var.name_prefix}basic"
  }
}

data "archive_file" "hello" {
  type             = "zip"
  output_path      = "${path.module}/.terraform/hello.zip"
  output_file_mode = "0644"

  source {
    filename = "main.py"
    content  = <<-EOT
      def handler(event, context):
          return {"statusCode": 200, "body": "hello"}
    EOT
  }
}

resource "aws_lambda_function" "hello" {
  function_name = "${var.name_prefix}basic"
  role          = aws_iam_role.hello.arn
  runtime       = "python3.14"
  handler       = "main.handler"

  filename         = data.archive_file.hello.output_path
  source_code_hash = data.archive_file.hello.output_base64sha256
}

resource "aws_iam_role" "hello" {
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
  role       = aws_iam_role.hello.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole"
}
