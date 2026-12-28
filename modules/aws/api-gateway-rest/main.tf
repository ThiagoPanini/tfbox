/**
 * Creates a REST API of Amazon API Gateway, imported from one OpenAPI document that the module writes from `routes` or
 * from `contract`, served at one stage with limits and logs.
 */

# The API, its url and its host read no variable that carries the ARN of a destination or of an authorizer, so that a
# function may receive the URL of the API without a cycle. For Terraform a variable is one node: reading only the
# timeout of an integration would already depend on its function.
resource "aws_api_gateway_rest_api" "this" {
  name        = var.name
  description = var.description == "" ? null : var.description

  api_key_source               = "HEADER"
  binary_media_types           = length(var.binary_media_types) == 0 ? null : var.binary_media_types
  minimum_compression_size     = var.minimum_compression_size_in_bytes
  disable_execute_api_endpoint = local.closed_endpoint
  security_policy              = local.security_policy
  endpoint_access_mode         = "BASIC"

  endpoint_configuration {
    types            = [var.private == null ? "REGIONAL" : "PRIVATE"]
    ip_address_type  = var.private == null ? var.ip_address_type : "dualstack"
    vpc_endpoint_ids = var.private == null ? null : var.private.vpc_endpoint_ids
  }

  tags = var.tags

  timeouts {
    create = "20m"
    update = "20m"
  }
}

resource "aws_api_gateway_deployment" "this" {
  rest_api_id = aws_api_gateway_rest_api.this.id
  triggers    = { document = sha1(aws_api_gateway_rest_api_put.this.body) }

  # AWS deletes no deployment that a stage is on.
  lifecycle {
    create_before_destroy = true
  }
}
