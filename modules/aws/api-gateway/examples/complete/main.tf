# Every option of the module. Further down are the routes, integrations and domain written outside
# of it, on the APIs that it creates.
module "api" {
  source = "../../"

  name        = "${var.name_prefix}complete"
  description = "Orders of a shop"

  integrations = {
    # The whole function fits in, and its timeout is compared with the wait of the API.
    orders = { lambda = aws_lambda_function.this["orders"] }

    # An alias, with the older format of the event and a shorter wait.
    live = {
      lambda             = { arn = aws_lambda_alias.live.arn, payload_format_version = "1.0" }
      timeout_in_seconds = 10
    }

    # As for a function of another account, its permission is written by hand, below.
    reports = { lambda = { arn = aws_lambda_function.this["reports"].arn, permission = false } }

    # A public URL, with the path and headers changed on the way there, and headers and the status on
    # the way back.
    site = {
      http = { url = "https://example.com" }

      request_parameters = {
        "overwrite:path"           = "$request.path"
        "append:header.x-shop"     = "orders"
        "remove:header.x-internal" = "''"
      }

      response_parameters = {
        "200" = { "append:header.x-shop" = "orders" }
        "404" = { "overwrite:statuscode" = "410" }
      }
    }

    # The body of the request goes to a queue, with no function in the middle, as a role that API
    # Gateway assumes.
    jobs = {
      service = {
        subtype  = "SQS-SendMessage"
        role_arn = aws_iam_role.queue.arn
        parameters = {
          QueueUrl    = aws_sqs_queue.jobs.url
          MessageBody = "$request.body"
        }
      }
    }
  }

  # The token of a login, which the API checks by itself, and a function of your own.
  authorizers = {
    # Any public issuer of OpenID Connect serves to show it.
    login = { jwt = { issuer = "https://token.actions.githubusercontent.com", audience = ["${var.name_prefix}complete"] } }

    # Its yes or no is kept for a minute, only for the route that asked.
    company = {
      lambda = { arn = aws_lambda_function.this["authorizer"].arn, cache_ttl_in_seconds = 60, timeout = 10 }
    }

    # The older format, with an IAM policy for an answer, and asked about every request.
    partners = {
      lambda = {
        arn                    = aws_lambda_function.this["authorizer"].arn
        identity_sources       = ["$request.header.x-api-key"]
        payload_format_version = "1.0"
        simple_responses       = false
      }
    }
  }

  routes = {
    "GET /health"        = { integration = "orders", authorization = "public" }
    "GET /orders"        = { integration = "orders", authorization = "iam", throttling = { rate_limit = 5, burst_limit = 10 } }
    "GET /orders/{id}"   = { integration = "live", authorization = "iam" }
    "GET /reports"       = { integration = "reports", authorization = "iam" }
    "GET /account"       = { integration = "orders", authorization = "login", scopes = ["orders/read"] }
    "GET /company"       = { integration = "orders", authorization = "company" }
    "GET /partners"      = { integration = "orders", authorization = "partners" }
    "GET /site/{proxy+}" = { integration = "site", authorization = "iam" }
    "POST /jobs"         = { integration = "jobs", authorization = "iam" }
    "$default"           = { integration = "orders", authorization = "iam" }

    # $default takes the preflight of a browser too, and is not public.
    "OPTIONS /{proxy+}" = { integration = "orders", authorization = "public" }
  }

  # A page of the shop may call the API, with its cookies.
  cors = {
    allow_origins      = ["https://shop.example.com"]
    allow_methods      = ["GET", "POST"]
    allow_headers      = ["authorization", "content-type"]
    expose_headers     = ["x-shop"]
    max_age_in_seconds = 300
    allow_credentials  = true
  }

  throttling = { rate_limit = 100, burst_limit = 50 }

  access_logs = {
    retention_in_days = 7
    format            = jsonencode({ requestId = "$context.requestId", routeKey = "$context.routeKey", status = "$context.status" })
  }

  # The public route opens nothing, because the only address of this API is closed.
  execute_api_endpoint = false

  ip_address_type  = "dualstack"
  detailed_metrics = true

  tags = {
    Name    = "${var.name_prefix}complete"
    example = "complete"
  }
}

# The routes of a contract, in place of routes, and no access logs. None of its operations is
# public, so the domain below opens nothing.
module "unlogged_api" {
  source = "../../"

  name = "${var.name_prefix}unlogged"

  integrations = {
    orders  = { lambda = aws_lambda_function.this["orders"] }
    reports = { lambda = aws_lambda_function.this["reports"] }
  }

  # The scheme of this name, in the security of the operations of the contract.
  authorizers = {
    login = { jwt = { issuer = "https://token.actions.githubusercontent.com", audience = ["${var.name_prefix}complete"] } }
  }

  contract = {
    openapi     = file("${path.module}/openapi.yaml")
    integration = "orders"

    # One operation goes elsewhere, with a limit of its own.
    operations = {
      getReport = { integration = "reports", throttling = { rate_limit = 2, burst_limit = 5 } }
    }
  }

  access_logs = { enabled = false }

  # Only the domain below reaches it.
  execute_api_endpoint = false

  tags = {
    Name = "${var.name_prefix}unlogged"
  }
}

data "archive_file" "functions" {
  type             = "zip"
  output_path      = "${path.module}/.terraform/functions.zip"
  output_file_mode = "0644"

  source {
    filename = "main.py"
    content  = <<-EOT
      def handler(event, context):
          return {"statusCode": 200, "body": "hello"}


      # Refuses every request, so the routes that ask it open nothing.
      def authorize(event, context):
          if event["version"] == "2.0":
              return {"isAuthorized": False}
          return {
              "principalId": "nobody",
              "policyDocument": {
                  "Version": "2012-10-17",
                  "Statement": [{"Effect": "Deny", "Action": "execute-api:Invoke", "Resource": event["methodArn"]}],
              },
          }
    EOT
  }
}

resource "aws_lambda_function" "this" {
  for_each = toset(["authorizer", "orders", "reports"])

  function_name = "${var.name_prefix}${each.key}"
  role          = aws_iam_role.function.arn
  runtime       = "python3.14"
  handler       = each.key == "authorizer" ? "main.authorize" : "main.handler"
  timeout       = 10

  filename         = data.archive_file.functions.output_path
  source_code_hash = data.archive_file.functions.output_base64sha256

  # The functions receive the URL of the API that calls them, which closes no cycle.
  environment {
    variables = {
      API_URL = module.api.url
    }
  }
}

resource "aws_lambda_alias" "live" {
  name             = "live"
  function_name    = aws_lambda_function.this["orders"].function_name
  function_version = "$LATEST"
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

# What the owner of a function of another account writes when the module writes no permission.
resource "aws_lambda_permission" "reports" {
  statement_id  = "${var.name_prefix}complete-reports"
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.this["reports"].function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${module.api.execution_arn}/*/*"
}

# A service behind a load balancer and a service of Cloud Map, reached through a VPC link.
resource "aws_apigatewayv2_route" "load_balancer" {
  api_id             = module.api.id
  route_key          = "ANY /app/{proxy+}"
  target             = "integrations/${aws_apigatewayv2_integration.load_balancer.id}"
  authorization_type = "JWT"
  authorizer_id      = module.api.authorizer_ids["login"]
}

resource "aws_apigatewayv2_integration" "load_balancer" {
  api_id             = module.api.id
  integration_type   = "HTTP_PROXY"
  integration_method = "ANY"
  integration_uri    = aws_lb_listener.https.arn
  connection_type    = "VPC_LINK"
  connection_id      = aws_apigatewayv2_vpc_link.main.id

  # HTTPS, checking the name on the certificate, which is also the Host of the requests.
  tls_config {
    server_name_to_verify = "orders.example.com"
  }

  request_parameters = {
    "overwrite:header.Host" = "orders.example.com"
  }
}

resource "aws_apigatewayv2_route" "service" {
  api_id             = module.api.id
  route_key          = "ANY /portal/{proxy+}"
  target             = "integrations/${aws_apigatewayv2_integration.service.id}"
  authorization_type = "CUSTOM"
  authorizer_id      = module.api.authorizer_ids["company"]
}

resource "aws_apigatewayv2_integration" "service" {
  api_id             = module.api.id
  integration_type   = "HTTP_PROXY"
  integration_method = "ANY"
  integration_uri    = aws_service_discovery_service.portal.arn
  connection_type    = "VPC_LINK"
  connection_id      = aws_apigatewayv2_vpc_link.main.id
}

data "aws_vpc" "default" {
  default = true
}

# Subnets of the zones of ca-central-1 that take a VPC link. In another region, name two that do.
data "aws_subnets" "link" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }

  filter {
    name   = "availability-zone-id"
    values = ["cac1-az1", "cac1-az2"]
  }
}

resource "aws_apigatewayv2_vpc_link" "main" {
  name               = "${var.name_prefix}complete"
  subnet_ids         = data.aws_subnets.link.ids
  security_group_ids = [aws_security_group.link.id]

  tags = {
    Name = "${var.name_prefix}complete"
  }
}

resource "aws_security_group" "link" {
  name        = "${var.name_prefix}complete-link"
  description = "VPC link of ${var.name_prefix}complete"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}complete-link"
  }
}

resource "aws_vpc_security_group_egress_rule" "link" {
  security_group_id            = aws_security_group.link.id
  description                  = "HTTPS to the load balancer"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.load_balancer.id
}

resource "aws_security_group" "load_balancer" {
  name        = "${var.name_prefix}complete-load-balancer"
  description = "Load balancer of ${var.name_prefix}complete"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}complete-load-balancer"
  }
}

resource "aws_vpc_security_group_ingress_rule" "load_balancer" {
  security_group_id            = aws_security_group.load_balancer.id
  description                  = "HTTPS from the VPC link"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.link.id
}

resource "aws_lb" "main" {
  name                       = "${var.name_prefix}app"
  internal                   = true
  load_balancer_type         = "application"
  subnets                    = data.aws_subnets.link.ids
  security_groups            = [aws_security_group.load_balancer.id]
  drop_invalid_header_fields = true
}

resource "aws_lb_listener" "https" {
  load_balancer_arn = aws_lb.main.arn
  port              = 443
  protocol          = "HTTPS"
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09"
  certificate_arn   = aws_iam_server_certificate.main.arn

  # Stands for a service: no task runs while this example is applied as a test.
  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "orders"
      status_code  = "200"
    }
  }
}

resource "aws_service_discovery_private_dns_namespace" "main" {
  name = "${var.name_prefix}complete.internal"
  vpc  = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}complete"
  }
}

# Without instances: a task of a service would register one.
resource "aws_service_discovery_service" "portal" {
  name = "${var.name_prefix}portal"

  dns_config {
    namespace_id = aws_service_discovery_private_dns_namespace.main.id

    dns_records {
      type = "SRV"
      ttl  = 10
    }
  }

  tags = {
    Name = "${var.name_prefix}portal"
  }
}

# A queue that the API writes to on its own, with a role that allows only that.
resource "aws_sqs_queue" "jobs" {
  name                    = "${var.name_prefix}complete"
  sqs_managed_sse_enabled = true
}

resource "aws_iam_role" "queue" {
  name                 = "${var.name_prefix}complete-queue"
  permissions_boundary = var.permissions_boundary_arn

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "apigateway.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "queue" {
  name = "${var.name_prefix}complete-queue"
  role = aws_iam_role.queue.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = "sqs:SendMessage"
      Resource = aws_sqs_queue.jobs.arn
    }]
  })
}

# A domain for the API without logs. The module creates none.
resource "aws_apigatewayv2_domain_name" "main" {
  domain_name = "${var.name_prefix}complete.example.com"

  domain_name_configuration {
    certificate_arn = aws_acm_certificate.domain.arn
    endpoint_type   = "REGIONAL"
    security_policy = "TLS_1_2"
  }

  tags = {
    Name = "${var.name_prefix}complete"
  }
}

resource "aws_apigatewayv2_api_mapping" "main" {
  api_id      = module.unlogged_api.id
  domain_name = aws_apigatewayv2_domain_name.main.id
  stage       = module.unlogged_api.stage_name
}

# One certificate that no client trusts, for the domain and for the load balancer, to need no real
# domain. For real use, ask ACM for one.
resource "aws_acm_certificate" "domain" {
  private_key      = tls_private_key.main.private_key_pem
  certificate_body = tls_self_signed_cert.main.cert_pem

  tags = {
    Name = "${var.name_prefix}complete"
  }

  # A new certificate must be there before the domain lets go of the old one.
  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_iam_server_certificate" "main" {
  name             = "${var.name_prefix}complete"
  certificate_body = tls_self_signed_cert.main.cert_pem
  # It stays in the state in clear, because this resource takes no write-only key.
  private_key = tls_private_key.main.private_key_pem
}

resource "tls_private_key" "main" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "main" {
  private_key_pem       = tls_private_key.main.private_key_pem
  dns_names             = ["${var.name_prefix}complete.example.com", "orders.example.com"]
  validity_period_hours = 24
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth"]

  subject {
    common_name = "orders.example.com"
  }
}
