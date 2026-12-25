module "service" {
  source = "../../"

  name               = "${var.name_prefix}basic"
  cluster_arn        = aws_ecs_cluster.main.arn
  subnet_ids         = data.aws_subnets.default.ids
  security_group_ids = [aws_security_group.service.id]
  execution_role_arn = aws_iam_role.execution.arn
  image              = "public.ecr.aws/docker/library/busybox:1.37"

  # No task runs while this example is applied as a test.
  desired_count = 0

  # ECS refuses a strategy with a provider that the cluster does not have yet.
  depends_on = [aws_ecs_cluster_capacity_providers.main]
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
  name = "${var.name_prefix}basic"
}

resource "aws_ecs_cluster_capacity_providers" "main" {
  cluster_name       = aws_ecs_cluster.main.name
  capacity_providers = ["FARGATE"]
}

# It lets nothing in or out. A service with tasks needs a rule that lets them reach the image.
resource "aws_security_group" "service" {
  name        = "${var.name_prefix}basic"
  description = "Tasks of the service ${var.name_prefix}basic"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}basic"
  }
}

resource "aws_iam_role" "execution" {
  name                 = "${var.name_prefix}basic-execution"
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
  role       = aws_iam_role.execution.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonECSTaskExecutionRolePolicy"
}
