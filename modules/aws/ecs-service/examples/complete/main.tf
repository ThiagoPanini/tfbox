module "service" {
  source = "../../"

  name               = "${var.name_prefix}complete"
  cluster_arn        = aws_ecs_cluster.main.arn
  subnet_ids         = data.aws_subnets.default.ids
  security_group_ids = [aws_security_group.service.id]
  execution_role_arn = aws_iam_role.this["execution"].arn
  task_role_arn      = aws_iam_role.this["task"].arn

  image            = "public.ecr.aws/docker/library/busybox:1.37"
  cpu              = 512
  memory           = 1024
  cpu_architecture = "ARM64"

  # No task runs while this example is applied as a test.
  desired_count         = 0
  wait_for_steady_state = false

  capacity_provider_strategy = [
    { capacity_provider = "FARGATE", base = 1, weight = 1 },
    { capacity_provider = "FARGATE_SPOT", weight = 3 },
  ]

  command      = ["sleep", "3600"]
  stop_timeout = 60

  environment_variables = {
    LOG_LEVEL = "info"
    STAGE     = "test"
  }

  # ECS only reads it when a task starts, so the parameter does not have to exist here.
  secrets = {
    API_TOKEN = local.api_token_arn
  }

  health_check = {
    command      = ["CMD-SHELL", "pidof sleep"]
    interval     = 10
    timeout      = 3
    retries      = 2
    start_period = 15
  }

  # A terminal in the container needs a disk that can be written to.
  enable_execute_command   = true
  readonly_root_filesystem = false

  log_retention_in_days = 7

  tags = {
    example = "complete"
  }

  # ECS refuses a strategy with a provider that the cluster does not have yet.
  depends_on = [aws_ecs_cluster_capacity_providers.main]
}

data "aws_region" "current" {}

data "aws_caller_identity" "current" {}

locals {
  api_token_arn = "arn:aws:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter/${var.name_prefix}complete/api-token"
}

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

resource "aws_ecs_cluster" "main" {
  name = "${var.name_prefix}complete"
}

resource "aws_ecs_cluster_capacity_providers" "main" {
  cluster_name       = aws_ecs_cluster.main.name
  capacity_providers = ["FARGATE", "FARGATE_SPOT"]
}

# It lets nothing in or out. A service with tasks needs a rule that lets them reach the image.
resource "aws_security_group" "service" {
  name        = "${var.name_prefix}complete"
  description = "Tasks of the service ${var.name_prefix}complete"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}complete"
  }
}

resource "aws_iam_role" "this" {
  for_each = toset(["execution", "task"])

  name                 = "${var.name_prefix}complete-${each.key}"
  permissions_boundary = var.permissions_boundary_arn

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "ecs-tasks.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy_attachment" "execution" {
  role       = aws_iam_role.this["execution"].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}

resource "aws_iam_role_policy" "read_secrets" {
  name = "${var.name_prefix}complete-read-secrets"
  role = aws_iam_role.this["execution"].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "ssm:GetParameters"
      Resource = local.api_token_arn
    }]
  })
}

resource "aws_iam_role_policy" "ecs_exec" {
  name = "${var.name_prefix}complete-ecs-exec"
  role = aws_iam_role.this["task"].name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ssmmessages:CreateControlChannel",
        "ssmmessages:CreateDataChannel",
        "ssmmessages:OpenControlChannel",
        "ssmmessages:OpenDataChannel",
      ]
      Resource = "*"
    }]
  })
}
