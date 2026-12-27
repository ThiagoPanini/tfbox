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

  # A terminal in the container needs a disk that can be written to and an image with a shell. This
  # one has none, so ECS Exec is only turned on here, and opens nothing.
  enable_execute_command   = true
  readonly_root_filesystem = false

  log_retention_in_days = 7

  # Enough for the tasks to start in a VPC with endpoints: ECR, CloudWatch and SSM answer inside the
  # VPC, and S3, where the layers of the image are, on addresses of its own.
  security_group = {
    vpc_id = data.aws_vpc.default.id

    egress_rules = {
      vpc = {
        description = "HTTPS to the endpoints of the VPC"
        ip_protocol = "tcp"
        from_port   = 443
        to_port     = 443
        cidr_ipv4   = data.aws_vpc.default.cidr_block
      }
      s3 = {
        description    = "HTTPS to S3"
        ip_protocol    = "tcp"
        from_port      = 443
        to_port        = 443
        prefix_list_id = data.aws_prefix_list.s3.id
      }
    }

    ingress_rules = {
      clients = {
        description                  = "HTTP from the clients of the service"
        ip_protocol                  = "tcp"
        from_port                    = 8080
        to_port                      = 8080
        referenced_security_group_id = aws_security_group.clients.id
      }
      private_ipv6 = {
        description = "HTTP from private IPv6 networks"
        ip_protocol = "tcp"
        from_port   = 8080
        to_port     = 8080
        cidr_ipv6   = "fd00::/8"
      }
    }
  }

  # What calls the service finds its tasks in the namespace, without a load balancer, and the module
  # writes the rules between the two groups.
  service_discovery = {
    namespace_id   = aws_service_discovery_private_dns_namespace.main.id
    security_group = { id = aws_security_group.api.id }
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

module "web" {
  source = "../../"

  name               = "${var.name_prefix}web"
  cluster_arn        = aws_ecs_cluster.main.arn
  subnet_ids         = data.aws_subnets.default.ids
  execution_role_arn = aws_iam_role.this["execution"].arn
  image              = "public.ecr.aws/docker/library/nginx:1.29"
  port               = 80

  # What nginx writes to on a read-only disk.
  writable_paths = {
    "/tmp"             = 16
    "/var/cache/nginx" = 32
    "/var/run"         = 1
  }

  # The module lets the load balancer in. A service with tasks also needs an egress rule that lets them
  # reach the image, as the service above has.
  security_group = {
    vpc_id       = data.aws_vpc.default.id
    egress_rules = {}
  }

  load_balancer = {
    rule = {
      listener_arn = aws_lb_listener.https.arn
      hosts        = ["www.example.com", "www.example.org"]
      paths        = ["/", "/index.html"]

      # The one of the listener is not valid for the second domain.
      certificate = { arn = aws_iam_server_certificate.web.arn }
    }

    security_group = { id = aws_security_group.load_balancer.id }

    deregistration_delay              = 15
    health_check_grace_period_seconds = 30

    health_check = {
      path                = "/index.html"
      matcher             = "200-299"
      interval            = 15
      timeout             = 6
      healthy_threshold   = 3
      unhealthy_threshold = 4
    }
  }

  # A service that answers requests has a minimum of 1 or more. With 0, no task runs while this
  # example is applied as a test.
  autoscaling = {
    min_capacity       = 0
    max_capacity       = 4
    cpu_target         = 60
    memory_target      = 80
    requests_target    = 1000
    scale_in_cooldown  = 600
    scale_out_cooldown = 30
  }

  tags = {
    Name    = "${var.name_prefix}web"
    example = "complete"
  }

  # ECS refuses a strategy with a provider that the cluster does not have yet.
  depends_on = [aws_ecs_cluster_capacity_providers.main]
}

# On the same listener, for the paths of its gRPC services.
module "grpc" {
  source = "../../"

  name               = "${var.name_prefix}grpc"
  cluster_arn        = aws_ecs_cluster.main.arn
  subnet_ids         = data.aws_subnets.default.ids
  execution_role_arn = aws_iam_role.this["execution"].arn
  image              = "docker.io/otel/opentelemetry-collector:0.140.0"
  port               = 4317

  # No task runs while this example is applied as a test.
  desired_count = 0

  security_group = {
    vpc_id       = data.aws_vpc.default.id
    egress_rules = {}
  }

  load_balancer = {
    protocol_version = "GRPC"

    rule = {
      listener_arn = aws_lb_listener.https.arn
      paths        = ["/opentelemetry.proto.collector.*"]
      priority     = 100
    }

    security_group = { id = aws_security_group.load_balancer.id }
  }

  tags = {
    Name    = "${var.name_prefix}grpc"
    example = "complete"
  }

  # ECS refuses a strategy with a provider that the cluster does not have yet.
  depends_on = [aws_ecs_cluster_capacity_providers.main]
}

module "tcp" {
  source = "../../"

  name               = "${var.name_prefix}tcp"
  cluster_arn        = aws_ecs_cluster.main.arn
  subnet_ids         = data.aws_subnets.default.ids
  execution_role_arn = aws_iam_role.this["execution"].arn
  image              = "public.ecr.aws/docker/library/redis:8.2"
  port               = 6379

  # What Redis writes to on a read-only disk.
  writable_paths = { "/data" = 64 }

  # No task runs while this example is applied as a test.
  desired_count = 0

  # The module lets the load balancer in, as in the service above.
  security_group = {
    vpc_id       = data.aws_vpc.default.id
    egress_rules = {}
  }

  # Clients connect over TLS, and the load balancer over plain TCP.
  load_balancer = {
    listener = {
      load_balancer_arn = aws_lb.network.arn
      port              = 6380
      protocol          = "TLS"
      certificate_arn   = aws_iam_server_certificate.main.arn

      # Only TLS 1.3, for clients that all have it.
      ssl_policy = "ELBSecurityPolicy-TLS13-1-3-PQ-2025-09"
    }

    security_group = { id = aws_security_group.network.id }
  }

  tags = {
    Name    = "${var.name_prefix}tcp"
    example = "complete"
  }

  # ECS refuses a strategy with a provider that the cluster does not have yet.
  depends_on = [aws_ecs_cluster_capacity_providers.main]
}

# A web server that sees the address of each client, on another port of the same load balancer.
module "site" {
  source = "../../"

  name               = "${var.name_prefix}site"
  cluster_arn        = aws_ecs_cluster.main.arn
  subnet_ids         = data.aws_subnets.default.ids
  execution_role_arn = aws_iam_role.this["execution"].arn
  image              = "public.ecr.aws/docker/library/nginx:1.29"
  port               = 80

  # What nginx writes to on a read-only disk.
  writable_paths = {
    "/tmp"             = 16
    "/var/cache/nginx" = 32
    "/var/run"         = 1
  }

  # No task runs while this example is applied as a test.
  desired_count = 0

  # The module writes no rule in a group that comes from outside. A service with tasks needs the ones
  # between this group and the one of the load balancer.
  security_group_ids = [aws_security_group.site.id]

  load_balancer = {
    listener = {
      load_balancer_arn  = aws_lb.network.arn
      port               = 80
      preserve_client_ip = true
    }

    vpc_id = data.aws_vpc.default.id

    # Any answer shows that the server is up.
    health_check = {
      path    = "/"
      matcher = "200-599"
    }
  }

  tags = {
    Name    = "${var.name_prefix}site"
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

data "aws_prefix_list" "s3" {
  name = "com.amazonaws.${data.aws_region.current.region}.s3"
}

# For whatever calls the service. It has no rule of its own.
resource "aws_security_group" "clients" {
  name        = "${var.name_prefix}complete-clients"
  description = "Clients of the service ${var.name_prefix}complete"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}complete-clients"
  }
}

# In the place of the VPC link of an HTTP API, which finds the service in the namespace.
resource "aws_security_group" "api" {
  name        = "${var.name_prefix}complete-api"
  description = "VPC link that calls the service ${var.name_prefix}complete"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}complete-api"
  }
}

# A namespace of its own, for the test alone. The ecs-cluster module creates one with
# service_discovery.
resource "aws_service_discovery_private_dns_namespace" "main" {
  name = "${var.name_prefix}complete.internal"
  vpc  = data.aws_vpc.default.id

  # The test role only creates a namespace with a Name tag that has the prefix of the tests.
  tags = {
    Name = "${var.name_prefix}complete"
  }
}

resource "aws_security_group" "site" {
  name        = "${var.name_prefix}complete-site"
  description = "Tasks of the service ${var.name_prefix}site"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}complete-site"
  }
}

resource "aws_lb" "application" {
  name               = "${var.name_prefix}app"
  load_balancer_type = "application"
  internal           = true
  subnets            = data.aws_subnets.default.ids
  security_groups    = [aws_security_group.load_balancer.id]

  drop_invalid_header_fields = true
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.application.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
  certificate_arn   = aws_iam_server_certificate.main.arn

  # For what no service asks for.
  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      status_code  = "404"
    }
  }
}

# Each service writes the rule that lets the load balancer reach it. Whoever calls the load balancer
# needs one here too.
resource "aws_security_group" "load_balancer" {
  name        = "${var.name_prefix}complete-load-balancer"
  description = "Load balancer in front of the services ${var.name_prefix}web and ${var.name_prefix}grpc"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}complete-load-balancer"
  }
}

resource "aws_lb" "network" {
  name               = "${var.name_prefix}net"
  load_balancer_type = "network"
  internal           = true
  subnets            = data.aws_subnets.default.ids

  # AWS does not let a Network Load Balancer that was created without a group have one later.
  security_groups = [aws_security_group.network.id]
}

resource "aws_security_group" "network" {
  name        = "${var.name_prefix}complete-network"
  description = "Load balancer in front of the services ${var.name_prefix}tcp and ${var.name_prefix}site"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}complete-network"
  }
}

# A certificate that needs no domain, for the test alone. A real one comes from ACM.
resource "tls_private_key" "main" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "main" {
  private_key_pem       = tls_private_key.main.private_key_pem
  dns_names             = ["www.example.com"]
  validity_period_hours = 24
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth"]

  subject {
    common_name = "www.example.com"
  }
}

resource "aws_iam_server_certificate" "main" {
  name             = "${var.name_prefix}complete"
  certificate_body = tls_self_signed_cert.main.cert_pem
  private_key      = tls_private_key.main.private_key_pem
}

# The one of the service itself, for the domain that the listener has no certificate for.
resource "tls_self_signed_cert" "web" {
  private_key_pem       = tls_private_key.main.private_key_pem
  dns_names             = ["www.example.org"]
  validity_period_hours = 24
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth"]

  subject {
    common_name = "www.example.org"
  }
}

resource "aws_iam_server_certificate" "web" {
  name             = "${var.name_prefix}complete-web"
  certificate_body = tls_self_signed_cert.web.cert_pem
  private_key      = tls_private_key.main.private_key_pem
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
