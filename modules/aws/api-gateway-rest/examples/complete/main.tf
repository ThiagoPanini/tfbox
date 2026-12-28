locals {
  # The actions of services that jobs does not run, each with what it requires. Their values come with the request, so
  # that none needs a resource, and the role of the queue allows none of them.
  other_actions = merge(
    { for action in ["DeleteMessage", "PurgeQueue", "ReceiveMessage"] : "SQS-${action}" => { QueueUrl = aws_sqs_queue.jobs.url } },
    { for subtype, names in {
      "AppConfig-GetConfiguration"       = ["Application", "ClientId", "Configuration", "Environment"]
      "EventBridge-PutEvents"            = ["Detail", "DetailType", "Source"]
      "Kinesis-PutRecord"                = ["Data", "PartitionKey", "StreamName"]
      "StepFunctions-StartExecution"     = ["StateMachineArn"]
      "StepFunctions-StartSyncExecution" = ["StateMachineArn"]
      "StepFunctions-StopExecution"      = ["ExecutionArn"]
    } : subtype => { for name in names : name => "$request.header.x-${lower(name)}" } },
  )
  # A handle comes with each request that deletes a message.
  action_parameters = merge(local.other_actions, {
    "SQS-DeleteMessage" = merge(local.other_actions["SQS-DeleteMessage"], { ReceiptHandle = "$request.header.x-receipthandle" })
  })

  # A VPC link is not taken in every zone. These are the ones left out of the table of
  # https://docs.aws.amazon.com/apigateway/latest/developerguide/http-api-vpc-links.html
  zones_without_vpc_link = ["ape1-az1", "apne1-az3", "apne2-az4", "cac1-az4", "euw3-az2", "use1-az3", "usw1-az2"]
  link_subnet_ids        = [for subnet in data.aws_subnet.default : subnet.id if !contains(local.zones_without_vpc_link, subnet.availability_zone_id)]
}

# Four APIs: a public one with routes, a VPC link and a domain of its own; one with a contract, which takes the link,
# the domain and a client of the first; and two private ones, in a network of their own, where the second takes the
# domain of the first. Further down are the neighbours of their destinations, the network and the certificate of the
# domains.
module "api" {
  source = "../../"

  name        = "${var.name_prefix}complete"
  description = "Orders of a shop"

  # A link into the default VPC, for the private destinations.
  vpc_link = { vpc_id = data.aws_vpc.default.id, subnet_ids = local.link_subnet_ids }

  integrations = merge({
    # The whole function fits in, and its timeout is compared with the wait of the API.
    orders = { lambda = aws_lambda_function.this["orders"] }

    # An alias, with a shorter wait.
    live = {
      lambda             = { arn = aws_lambda_alias.live.arn, payload_format_version = "1.0" }
      timeout_in_seconds = 10
    }

    # As for a function of another account, its permission is written by hand, below.
    reports = { lambda = { arn = aws_lambda_function.this["reports"].arn, permission = false } }

    # A function that answers as it goes.
    stream = { lambda = aws_lambda_function.stream, response_streaming = true }

    # A load balancer on HTTPS, which the module lets the link reach. The name on its certificate is also the Host of
    # the requests, and the path of the caller is the one asked to it.
    app = {
      load_balancer = {
        listener_arn   = aws_lb_listener.https.arn
        server_name    = "orders.example.com"
        security_group = { id = aws_security_group.load_balancer.id }
      }
      request_parameters = { "overwrite:path" = "/v1/$request.path.proxy" }
      response_streaming = true
    }

    # A public URL, with the path of the route in it, and a header and a query string set on the way there, which
    # answers as it goes.
    site = {
      http               = { url = "https://example.com/{proxy}" }
      response_streaming = true
      request_parameters = {
        "overwrite:header.x-shop"      = "orders"
        "overwrite:querystring.source" = "api"
      }
    }

    # The body of the request goes to a queue, with no function in the middle, as a role that API Gateway assumes,
    # with who asked in an attribute of the message.
    jobs = {
      service = {
        subtype  = "SQS-SendMessage"
        role_arn = aws_iam_role.queue.arn
        parameters = {
          QueueUrl          = aws_sqs_queue.jobs.url
          MessageBody       = "$request.body"
          MessageAttributes = jsonencode({ caller = { DataType = "String", StringValue = "$${context.authorizer.claims.sub}" } })
        }
      }
    }

    # Any action of any service, with a template of your own: here, the same queue in its other protocol.
    form = {
      service = {
        action        = "sqs:path/${join("/", slice(split("/", aws_sqs_queue.jobs.url), 3, 5))}"
        role_arn      = aws_iam_role.queue.arn
        template      = "Action=SendMessage&MessageBody=$util.urlEncode($input.body)"
        content_types = ["application/json", "text/plain"]
      }
      request_parameters = { "overwrite:header.Content-Type" = "application/x-www-form-urlencoded" }
    }

    # A fixed answer, with nothing behind it.
    status = { mock = { headers = { "Content-Type" = "text/plain" }, body = "up" } }
    }, {
    for subtype, parameters in local.action_parameters : subtype => {
      service = {
        subtype    = subtype
        role_arn   = aws_iam_role.queue.arn
        parameters = parameters
      }
    }
  })

  # A token of a login, which the API checks by itself, a function of your own, in its two kinds, and a user pool.
  authorizers = {
    # Any public issuer of OpenID Connect serves to show it.
    login = {
      jwt = {
        issuer        = "https://token.actions.githubusercontent.com"
        audience      = ["${var.name_prefix}complete"]
        algorithms    = ["RS256"]
        claims        = { repository = "acme/shop" }
        other_issuers = [{ issuer = "https://accounts.google.com", audience = ["${var.name_prefix}complete"] }]
      }
    }

    # Its yes or no is kept for a minute, only for the route that asked.
    company = {
      lambda = {
        arn                    = aws_lambda_function.this["authorizer"].arn
        identity_sources       = ["$request.header.x-token"]
        cache_ttl_in_seconds   = 60
        payload_format_version = "1.0"
        simple_responses       = false
        timeout                = 10
      }
    }

    # Receives only the token.
    partners = { lambda = { arn = aws_lambda_function.this["authorizer"].arn, type = "token" } }

    members = { cognito = { user_pool_arns = [aws_cognito_user_pool.main.arn] } }
  }

  routes = merge({
    "GET /health"        = { integration = "status", authorization = "public" }
    "GET /orders"        = { integration = "orders", authorization = "iam", throttling = { rate_limit = 5, burst_limit = 10 } }
    "GET /orders/{id}"   = { integration = "live", authorization = "iam" }
    "GET /reports"       = { integration = "reports", authorization = "iam" }
    "GET /export"        = { integration = "stream", authorization = "iam" }
    "GET /account"       = { integration = "orders", authorization = "login", scopes = ["orders/read"] }
    "GET /company"       = { integration = "orders", authorization = "company" }
    "GET /partners"      = { integration = "orders", authorization = "partners", api_key_required = true }
    "GET /members"       = { integration = "orders", authorization = "members" }
    "GET /site/{proxy+}" = { integration = "site", authorization = "iam" }
    "POST /jobs"         = { integration = "jobs", authorization = "login" }
    "POST /form"         = { integration = "form", authorization = "iam" }
    "ANY /app/{proxy+}"  = { integration = "app", authorization = "login" }

    # A limit of a greedy path, on every method of it.
    "ANY /files/{proxy+}" = { integration = "orders", authorization = "iam", throttling = { rate_limit = 2, burst_limit = 2 } }

    "$default" = { integration = "orders", authorization = "iam" }
    }, {
    for subtype in keys(local.action_parameters) : "POST /actions/${subtype}" => { integration = subtype, authorization = "iam" }
  })

  # The pages of the shop may call the API, with their cookies.
  cors = {
    allow_origins      = ["https://shop.example.com", "https://admin.example.com"]
    allow_methods      = ["GET", "POST"]
    allow_headers      = ["authorization", "content-type"]
    expose_headers     = ["x-shop"]
    max_age_in_seconds = 300
    allow_credentials  = true
  }

  throttling = { rate_limit = 100, burst_limit = 50 }

  # A client with a key of its own, limited and counted.
  usage_plans = {
    partners = {
      throttling = { rate_limit = 10, burst_limit = 5 }
      quota      = { limit = 1000, period = "MONTH" }
      clients    = { acme = {} }
    }
  }

  web_acl = { arn = aws_wafv2_web_acl.main.arn }

  # A domain that the module creates, which closes the address of AWS. It has no DNS record, so the public route opens
  # nothing.
  domain = {
    name        = "${var.name_prefix}complete.example.com"
    certificate = { arn = aws_acm_certificate.domain.arn }
  }
  ip_address_type = "dualstack"

  access_logs = {
    retention_in_days = 7
    format            = jsonencode({ requestId = "$context.requestId", routeKey = "$context.httpMethod $context.resourcePath", status = "$context.status" })
  }
  xray_tracing = true

  gateway_responses = {
    THROTTLED     = { status_code = 503, headers = { "Retry-After" = "1" } }
    ACCESS_DENIED = { body = "{\"message\":\"Access denied\"}" }
  }

  # A function receives an image in base64 and may answer one. No template of a service takes this type.
  binary_media_types                = ["image/png"]
  minimum_compression_size_in_bytes = 1024

  tags = {
    Name    = "${var.name_prefix}complete"
    example = "complete"
  }
}

# The routes of a contract, annotated for API Gateway and checked against its schemas, in place of routes. It takes the
# link, the domain and the client of the API above, and writes no access log.
module "contract_api" {
  source = "../../"

  name = "${var.name_prefix}contract"

  vpc_link_id = module.api.vpc_link_id

  integrations = {
    orders = { lambda = aws_lambda_function.this["orders"] }
    # The link is of the API above, and so are the rules of the groups: none is written here.
    app = { load_balancer = { listener_arn = aws_lb_listener.https.arn, server_name = "orders.example.com" } }
  }

  # The scheme of this name, in the security of the operations of the contract. Its token comes in a header of its own.
  authorizers = {
    login = {
      jwt = {
        issuer          = "https://token.actions.githubusercontent.com"
        audience        = ["${var.name_prefix}complete"]
        identity_source = "$request.header.x-token"
      }
    }
  }

  contract = {
    openapi     = file("${path.module}/openapi.yaml")
    integration = "orders"
    validation  = "all"

    operations = {
      listOrders             = { throttling = { rate_limit = 2, burst_limit = 5 } }
      createOrder            = { integration = "app" }
      "GET /partners/orders" = { api_key_required = true }
    }
  }

  # The key that the client already has.
  usage_plans = {
    partners = { clients = { acme = { key = { id = module.api.client_key_ids["acme"] } } } }
  }

  # Only addresses of the documentation range get in, so nobody does.
  policy = {
    json = jsonencode({
      Version = "2012-10-17"
      Statement = [
        { Effect = "Allow", Principal = "*", Action = "execute-api:Invoke", Resource = "execute-api:/*" },
        {
          Effect    = "Deny"
          Principal = "*"
          Action    = "execute-api:Invoke"
          Resource  = "execute-api:/*"
          Condition = { NotIpAddress = { "aws:SourceIp" = ["192.0.2.0/24"] } }
        },
      ]
    })
  }

  stage_name      = "v1"
  stage_variables = { environment = "test" }

  access_logs      = { enabled = false }
  execution_logs   = { level = "INFO", write_bodies = true }
  detailed_metrics = true

  # The domain of the API above, on a path of its own. Taking it from the output of that API makes this one wait until
  # the domain exists.
  domain = { name = module.api.domain_name, path = "contract/v1" }

  tags = {
    Name = "${var.name_prefix}contract"
  }
}

# A private API, which answers only through the endpoint of execute-api of its network, also at a name of its own.
module "private_api" {
  source = "../../"

  name = "${var.name_prefix}private"

  integrations = {
    orders = { lambda = aws_lambda_function.this["orders"] }
  }

  routes = {
    "GET /orders" = { integration = "orders", authorization = "iam" }
  }

  private = { vpc_endpoint_ids = [aws_vpc_endpoint.execute_api.id] }

  # The domain of api takes two APIs, one on a path with two levels, which only TLS_1_2 takes.
  domain = {
    name            = "${var.name_prefix}private.example.com"
    certificate     = { arn = aws_acm_certificate.domain.arn }
    security_policy = "SecurityPolicy_TLS13_1_2_PFS_PQ_2025_09"
  }

  tags = {
    Name = "${var.name_prefix}private"
  }
}

# A second private API, on a path of the private name above, which takes it by its ID, as a name that exists does.
module "mapped_api" {
  source = "../../"

  name = "${var.name_prefix}mapped"

  integrations = {
    status = { mock = { body = "up" } }
  }

  routes = {
    "GET /status" = { integration = "status", authorization = "iam" }
  }

  private = { vpc_endpoint_ids = [aws_vpc_endpoint.execute_api.id] }

  domain = {
    name = module.private_api.domain_name
    id   = module.private_api.domain_id
    path = "status"
  }

  tags = {
    Name = "${var.name_prefix}mapped"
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
  name             = "${var.name_prefix}live"
  function_name    = aws_lambda_function.this["orders"].function_name
  function_version = "$LATEST"
}

# A function that answers as it goes takes the streaming format of Lambda, which Node.js writes.
data "archive_file" "stream" {
  type             = "zip"
  output_path      = "${path.module}/.terraform/stream.zip"
  output_file_mode = "0644"

  source {
    filename = "main.mjs"
    content  = <<-EOT
      export const handler = awslambda.streamifyResponse(async (event, stream) => {
        const answer = awslambda.HttpResponseStream.from(stream, { statusCode: 200, headers: { "content-type": "text/plain" } });
        answer.write("hello ");
        answer.end("world");
      });
    EOT
  }
}

resource "aws_lambda_function" "stream" {
  function_name = "${var.name_prefix}stream"
  role          = aws_iam_role.function.arn
  runtime       = "nodejs24.x"
  handler       = "main.handler"
  timeout       = 10

  filename         = data.archive_file.stream.output_path
  source_code_hash = data.archive_file.stream.output_base64sha256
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

data "aws_vpc" "default" {
  default = true
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

data "aws_subnet" "default" {
  for_each = toset(data.aws_subnets.default.ids)

  id = each.value
}

resource "aws_security_group" "load_balancer" {
  name        = "${var.name_prefix}complete-load-balancer"
  description = "Load balancer of ${var.name_prefix}complete"
  vpc_id      = data.aws_vpc.default.id

  tags = {
    Name = "${var.name_prefix}complete-load-balancer"
  }
}

resource "aws_lb" "main" {
  name                       = "${var.name_prefix}app"
  internal                   = true
  load_balancer_type         = "application"
  subnets                    = local.link_subnet_ids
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

resource "aws_cognito_user_pool" "main" {
  name = "${var.name_prefix}complete"

  tags = {
    Name = "${var.name_prefix}complete"
  }
}

# Without rules, it lets every request through: it shows where the rules of yours go.
resource "aws_wafv2_web_acl" "main" {
  name  = "${var.name_prefix}complete"
  scope = "REGIONAL"

  default_action {
    allow {}
  }

  visibility_config {
    cloudwatch_metrics_enabled = false
    metric_name                = "${var.name_prefix}complete"
    sampled_requests_enabled   = false
  }

  tags = {
    Name = "${var.name_prefix}complete"
  }
}

# The network of the private API, with no way in or out, and the endpoint that reaches it.
data "aws_region" "current" {}

# Zones that the account has without asking, leaving out the ones that services of API Gateway are not in.
data "aws_availability_zones" "available" {
  state            = "available"
  exclude_zone_ids = ["use1-az3", "cac1-az3", "cac1-az4"]

  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

resource "aws_vpc" "private" {
  cidr_block = "10.0.0.0/24"

  tags = {
    Name = "${var.name_prefix}private"
  }
}

# Every network brings a default group. It is emptied, and named as the rest of the network is.
resource "aws_default_security_group" "private" {
  vpc_id = aws_vpc.private.id

  tags = {
    Name = "${var.name_prefix}private"
  }
}

resource "aws_subnet" "private" {
  vpc_id            = aws_vpc.private.id
  cidr_block        = "10.0.0.0/26"
  availability_zone = data.aws_availability_zones.available.names[0]

  tags = {
    Name = "${var.name_prefix}private"
  }
}

resource "aws_security_group" "endpoint" {
  name        = "${var.name_prefix}private-endpoint"
  description = "Endpoint of execute-api of ${var.name_prefix}private"
  vpc_id      = aws_vpc.private.id

  tags = {
    Name = "${var.name_prefix}private-endpoint"
  }
}

# The callers of the private API are in this network.
resource "aws_vpc_security_group_ingress_rule" "endpoint" {
  security_group_id = aws_security_group.endpoint.id
  description       = "HTTPS from the network of ${var.name_prefix}private"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = aws_vpc.private.cidr_block

  tags = {
    Name = "${var.name_prefix}private-endpoint"
  }
}

resource "aws_vpc_endpoint" "execute_api" {
  vpc_id             = aws_vpc.private.id
  service_name       = "com.amazonaws.${data.aws_region.current.region}.execute-api"
  vpc_endpoint_type  = "Interface"
  subnet_ids         = [aws_subnet.private.id]
  security_group_ids = [aws_security_group.endpoint.id]

  tags = {
    Name = "${var.name_prefix}private"
  }
}

# One certificate that no client trusts, for the domains and for the load balancer, to need no real domain. For real
# use, ask ACM for one.
resource "aws_acm_certificate" "domain" {
  private_key      = tls_private_key.main.private_key_pem
  certificate_body = tls_self_signed_cert.main.cert_pem

  tags = {
    Name = "${var.name_prefix}complete"
  }

  # A new certificate must be there before a domain lets go of the old one.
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
  dns_names             = ["${var.name_prefix}complete.example.com", "${var.name_prefix}private.example.com", "orders.example.com"]
  validity_period_hours = 24
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth"]

  subject {
    common_name = "orders.example.com"
  }
}
