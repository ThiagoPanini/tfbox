module "service" {
  source = "../../"

  name               = "${var.name_prefix}complete"
  cluster_arn        = aws_ecs_cluster.main.arn
  subnet_ids         = data.aws_subnets.default.ids
  execution_role_arn = aws_iam_role.this["execution"].arn
  task_role_arn      = aws_iam_role.this["task"].arn

  build = {
    source_dir  = "${path.module}/app"
    args        = { VERSION = "1.4.0" }
    keep_images = 5
  }

  cpu              = 512
  memory           = 1024
  cpu_architecture = "ARM64"

  wait_for_steady_state = false

  capacity_provider_strategy = [
    { capacity_provider = "FARGATE", base = 1, weight = 1 },
    { capacity_provider = "FARGATE_SPOT", weight = 3 },
  ]

  command      = ["--port", "8080"]
  port         = 8080
  stop_timeout = 60

  environment_variables = {
    LOG_LEVEL = "info"
    STAGE     = "test"
  }

  # ECS only reads it when a task starts, so the parameter does not have to exist here.
  secrets = {
    API_TOKEN = local.api_token_arn
  }

  # The image has no shell, which "CMD-SHELL" would need.
  health_check = {
    command      = ["CMD", "/server", "health"]
    interval     = 10
    timeout      = 3
    retries      = 2
    start_period = 15
  }

  # A terminal in the container needs a disk that can be written to.
  enable_execute_command   = true
  readonly_root_filesystem = false

  log_retention_in_days = 7

  # The tasks only talk to the VPC. A service with tasks needs rules that let them reach the image.
  security_group = {
    vpc_id = data.aws_vpc.default.id

    egress_rules = {
      https = {
        description = "HTTPS to the VPC"
        ip_protocol = "tcp"
        from_port   = 443
        to_port     = 443
        cidr_ipv4   = data.aws_vpc.default.cidr_block
      }
    }

    ingress_rules = {
      http = {
        description = "HTTP from the VPC"
        ip_protocol = "tcp"
        from_port   = 8080
        to_port     = 8080
        cidr_ipv4   = data.aws_vpc.default.cidr_block
      }
    }
  }

  # The service has no tasks until a message arrives. None does while this example is applied as a
  # test, so no task runs.
  autoscaling = {
    min_capacity = 0
    max_capacity = 5

    queue_steps = {
      name = aws_sqs_queue.jobs.name
      scale_out = [
        { messages = 1, add = 1 },
        { messages = 100, add = 3 },
      ]
    }
  }

  tags = {
    Name    = "${var.name_prefix}complete"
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

resource "aws_sqs_queue" "jobs" {
  name                    = "${var.name_prefix}complete-jobs"
  sqs_managed_sse_enabled = true
}

resource "aws_ecs_cluster" "main" {
  name = "${var.name_prefix}complete"
}

resource "aws_ecs_cluster_capacity_providers" "main" {
  cluster_name       = aws_ecs_cluster.main.name
  capacity_providers = ["FARGATE", "FARGATE_SPOT"]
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
