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

  # The default VPC, so that the example needs no network of its own. A function in a network loses its
  # access to the internet, and this one calls nothing.
  vpc = {
    subnet_ids         = [for subnet in data.aws_subnet.default : subnet.id]
    security_group_ids = [data.aws_security_group.default.id]
  }

  tags = {
    example = "complete"
  }
}

# The same code from a zip that is ready, with what the other function takes from the layer inside it.
module "function_from_package" {
  source = "../../"

  name         = "${var.name_prefix}complete-package"
  package_file = data.archive_file.package.output_path
  runtime      = "python3.14"
  handler      = "main.handler"
  role_arn     = aws_iam_role.function.arn

  environment_variables = {
    GREETED = "world"
  }
}

# It stands for the package that another repository builds, and that you download before the plan.
data "archive_file" "package" {
  type             = "zip"
  output_path      = "${path.module}/.terraform/package.zip"
  output_file_mode = "0644"

  source {
    filename = "main.py"
    content  = file("${path.module}/src/main.py")
  }

  source {
    filename = "greeting.py"
    content  = file("${path.module}/layer/python/greeting.py")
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

# What Lambda needs to manage the network interfaces of a function in a VPC.
resource "aws_iam_role_policy_attachment" "network" {
  role       = aws_iam_role.function.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSLambdaVPCAccessExecutionRole"
}

data "aws_availability_zones" "available" {
  state = "available"
  # Without the zones that some AWS services cannot use.
  exclude_zone_ids = ["use1-az3", "cac1-az3", "cac1-az4"]

  # Local Zones and Wavelength Zones are the ones an account has to opt in to.
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnet" "default" {
  for_each = toset(slice(data.aws_availability_zones.available.names, 0, 2))

  vpc_id            = data.aws_vpc.default.id
  availability_zone = each.value
  default_for_az    = true
}

data "aws_security_group" "default" {
  vpc_id = data.aws_vpc.default.id
  name   = "default"
}
