module "function" {
  source = "../../"

  name        = "${var.name_prefix}complete"
  description = "Greets whoever the environment names"

  source_dir    = "${path.module}/src"
  runtime       = "python3.14"
  handler       = "main.handler"
  architectures = ["arm64"]
  layers        = [aws_lambda_layer_version.greeting.arn]

  role_arn    = aws_iam_role.function.arn
  timeout     = 30
  memory_size = 256

  environment_variables = {
    GREETED = "world"
  }

  log_retention_in_days = 7

  # So far away that the function never runs while this example is applied as a test.
  schedule = {
    expression = "cron(0 12 1 1 ? 2099)"
  }

  tags = {
    example = "complete"
  }
}

data "archive_file" "layer" {
  type             = "zip"
  source_dir       = "${path.module}/layer"
  output_path      = "${path.module}/.terraform/layer.zip"
  output_file_mode = "0644"
}

resource "aws_lambda_layer_version" "greeting" {
  layer_name       = "${var.name_prefix}complete"
  filename         = data.archive_file.layer.output_path
  source_code_hash = data.archive_file.layer.output_base64sha256
}

resource "aws_iam_role" "function" {
  name                 = "${var.name_prefix}complete"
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
