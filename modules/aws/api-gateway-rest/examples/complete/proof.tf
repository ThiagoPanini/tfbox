# A proof that runs once: a function calls an API of this module with real requests, and tells what came back in the
# output `proof`, whose `failed` must be empty. The next commit takes this file and index.mjs out.
#
# This first API publishes the keys that the tokens of the function are signed with.
module "issuer" {
  source = "../../"

  name         = "${var.name_prefix}issuer"
  integrations = { proof = { lambda = { arn = aws_lambda_function.proof["handler"].arn } } }
  routes       = { "GET /{proxy+}" = { integration = "proof", authorization = "public" } }

  tags = { Name = "${var.name_prefix}issuer" }
}

# AWS reads the discovery document of an issuer as it takes the API that trusts it, and a new stage takes some seconds
# to answer. The function returns once it does.
resource "aws_lambda_invocation" "issuer" {
  function_name = aws_lambda_function.proof["handler"].function_name
  input         = jsonencode({ wait = "https://${module.issuer.host}/${module.issuer.stage_name}" })

  depends_on = [module.issuer]
}

module "proof" {
  source = "../../"

  name = "${var.name_prefix}proof"

  integrations = {
    echo   = { lambda = { arn = aws_lambda_function.proof["handler"].arn } }
    stream = { lambda = { arn = aws_lambda_function.proof["stream"].arn }, response_streaming = true }
    page   = { mock = { headers = { Content-Type = "text/html" }, body = "<p>page</p>" } }

    through = {
      http = { url = "https://${module.issuer.host}/${module.issuer.stage_name}/echo/{proxy}" }
      request_parameters = {
        "overwrite:header.x-forwarded-tenant" = "$request.header.X-Tenant"
        "overwrite:header.x-user"             = "$context.authorizer.claims.sub"
      }
    }

    send = { service = {
      subtype  = "SQS-SendMessage"
      role_arn = aws_iam_role.proof["apigateway"].arn
      parameters = {
        QueueUrl          = aws_sqs_queue.proof.url
        MessageBody       = "$5|$${request.header.X-Tenant}|$${context.authorizer.claims.sub}|$${request.body.text}"
        DelaySeconds      = "$request.querystring.delay"
        MessageAttributes = "$request.body.attributes"
      }
    } }
    receive = { service = {
      subtype  = "SQS-ReceiveMessage"
      role_arn = aws_iam_role.proof["apigateway"].arn
      parameters = {
        QueueUrl              = aws_sqs_queue.proof.url
        MessageAttributeNames = jsonencode(["All"])
        WaitTimeSeconds       = "20"
      }
    } }
    delete = { service = {
      subtype    = "SQS-DeleteMessage"
      role_arn   = aws_iam_role.proof["apigateway"].arn
      parameters = { QueueUrl = aws_sqs_queue.proof.url, ReceiptHandle = "$request.querystring.receipt" }
    } }
    template = {
      service = {
        action   = "sqs:path/${join("/", slice(split("/", aws_sqs_queue.proof.url), 3, 5))}"
        role_arn = aws_iam_role.proof["apigateway"].arn
        template = "Action=SendMessage&MessageBody=$util.urlEncode($input.body)"
      }
      request_parameters = { "overwrite:header.Content-Type" = "application/x-www-form-urlencoded" }
    }
  }

  authorizers = { login = { jwt = { issuer = jsondecode(aws_lambda_invocation.issuer.result).issuer, audience = ["proof"] } } }

  routes = {
    "GET /page"             = { integration = "page", authorization = "public" }
    "GET /me"               = { integration = "echo", authorization = "login", scopes = ["proof/read"] }
    "GET /through/{proxy+}" = { integration = "through", authorization = "login" }
    "POST /messages"        = { integration = "send", authorization = "login" }
    "GET /messages"         = { integration = "receive", authorization = "login" }
    "DELETE /messages"      = { integration = "delete", authorization = "login" }
    "POST /template"        = { integration = "template", authorization = "login" }
    "GET /keyed"            = { integration = "echo", authorization = "public", api_key_required = true }
    "GET /cached"           = { integration = "echo", authorization = "public", cache = { key_parameters = [] } }
    "GET /mine"             = { integration = "echo", authorization = "login", cache = { key_parameters = [] } }
    "GET /stream"           = { integration = "stream", authorization = "public" }
    "$default"              = { integration = "echo", authorization = "public" }
  }

  cache       = {}
  usage_plans = { partners = { clients = { acme = {} } } }

  cors = {
    allow_origins = ["https://shop.example.com", "https://admin.example.com"]
    allow_methods = ["GET", "POST"]
    allow_headers = ["authorization", "content-type"]
  }

  domain = {
    name        = "${var.name_prefix}proof.example.com"
    path        = "v1"
    certificate = { arn = aws_acm_certificate.proof.arn }
  }

  tags = { Name = "${var.name_prefix}proof" }
}

data "archive_file" "proof" {
  type             = "zip"
  source_file      = "${path.module}/index.mjs"
  output_path      = "${path.module}/.terraform/proof.zip"
  output_file_mode = "0644"
}

resource "aws_lambda_function" "proof" {
  for_each = { handler = 300, stream = 30 }

  function_name = "${var.name_prefix}proof-${each.key}"
  role          = aws_iam_role.proof["lambda"].arn
  runtime       = "nodejs24.x"
  handler       = "index.${each.key}"
  timeout       = each.value
  memory_size   = 512

  filename         = data.archive_file.proof.output_path
  source_code_hash = data.archive_file.proof.output_base64sha256

  environment {
    variables = { KEY = tls_private_key.proof.private_key_pem }
  }
}

data "aws_api_gateway_api_key" "proof" {
  id = module.proof.client_key_ids["acme"]
}

resource "aws_lambda_invocation" "proof" {
  function_name = aws_lambda_function.proof["handler"].function_name

  input = jsonencode({
    connect = module.proof.dns_name
    host    = module.proof.host
    base    = trimprefix(module.proof.url, "https://${module.proof.host}")
    issuer  = "https://${module.issuer.host}/${module.issuer.stage_name}"
    api_key = data.aws_api_gateway_api_key.proof.value
  })

  # Everything of the API, and not only what the input reads, and what the role of its actions may do.
  depends_on = [aws_iam_role_policy.proof, module.proof]
}

resource "aws_sqs_queue" "proof" {
  name                    = "${var.name_prefix}proof"
  sqs_managed_sse_enabled = true
}

resource "aws_iam_role" "proof" {
  for_each = toset(["apigateway", "lambda"])

  name                 = "${var.name_prefix}proof-${each.key}"
  permissions_boundary = var.permissions_boundary_arn

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = "${each.key}.amazonaws.com" }
    }]
  })
}

resource "aws_iam_role_policy" "proof" {
  name = "${var.name_prefix}proof"
  role = aws_iam_role.proof["apigateway"].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["sqs:SendMessage", "sqs:ReceiveMessage", "sqs:DeleteMessage"]
      Resource = aws_sqs_queue.proof.arn
    }]
  })
}

resource "tls_private_key" "proof" {
  algorithm = "RSA"
  rsa_bits  = 2048
}

resource "tls_self_signed_cert" "proof" {
  private_key_pem       = tls_private_key.proof.private_key_pem
  dns_names             = ["${var.name_prefix}proof.example.com"]
  validity_period_hours = 24
  allowed_uses          = ["digital_signature", "key_encipherment", "server_auth"]

  subject {
    common_name = "proof.example.com"
  }
}

resource "aws_acm_certificate" "proof" {
  private_key      = tls_private_key.proof.private_key_pem
  certificate_body = tls_self_signed_cert.proof.cert_pem

  tags = { Name = "${var.name_prefix}proof" }

  lifecycle {
    create_before_destroy = true
  }
}
