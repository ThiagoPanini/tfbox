resource "aws_api_gateway_domain_name" "this" {
  count = var.domain == null ? 0 : var.domain.certificate == null ? 0 : 1

  domain_name                            = var.domain.name
  certificate_arn                        = var.private == null ? null : var.domain.certificate.arn
  regional_certificate_arn               = var.private == null ? var.domain.certificate.arn : null
  security_policy                        = var.domain.security_policy
  endpoint_access_mode                   = startswith(var.domain.security_policy, "SecurityPolicy_") ? "BASIC" : null
  ownership_verification_certificate_arn = var.domain.mutual_tls == null ? null : var.domain.mutual_tls.ownership_verification_certificate_arn

  # A private name refuses everyone until its own policy lets them in.
  policy = var.private == null ? null : jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { AWS = "*" }
      Action    = "execute-api:Invoke"
      Resource  = "*"
      Condition = { StringEquals = { "aws:SourceVpce" = var.private.vpc_endpoint_ids } }
    }]
  })

  endpoint_configuration {
    types           = [var.private == null ? "REGIONAL" : "PRIVATE"]
    ip_address_type = var.private == null ? var.ip_address_type : "dualstack"
  }

  dynamic "mutual_tls_authentication" {
    for_each = var.domain.mutual_tls[*]

    content {
      truststore_uri     = mutual_tls_authentication.value.truststore_uri
      truststore_version = mutual_tls_authentication.value.truststore_version
    }
  }

  tags = var.tags
}

# Takes a path with more than one level, and an HTTP API on the same name. Not a private name.
resource "aws_apigatewayv2_api_mapping" "this" {
  count = var.domain != null && var.private == null ? 1 : 0

  api_id          = aws_api_gateway_rest_api.this.id
  domain_name     = local.domain_name
  stage           = aws_api_gateway_stage.this.stage_name
  api_mapping_key = var.domain.path

  # A name only leads to a new stage once its limits and its web ACL are on. A renamed stage is the one exception,
  # for the old one and its web ACL: see the header in main.tf.
  depends_on = [
    aws_api_gateway_method_settings.default,
    aws_api_gateway_method_settings.route,
    aws_wafv2_web_acl_association.this,
  ]
}

resource "aws_api_gateway_base_path_mapping" "private" {
  count = var.domain != null && var.private != null ? 1 : 0

  api_id         = aws_api_gateway_rest_api.this.id
  domain_name    = local.domain_name
  domain_name_id = var.domain.certificate == null ? var.domain.id : aws_api_gateway_domain_name.this[0].domain_name_id
  stage_name     = aws_api_gateway_stage.this.stage_name
  base_path      = var.domain.path == "" ? null : var.domain.path

  depends_on = [
    aws_api_gateway_method_settings.default,
    aws_api_gateway_method_settings.route,
    aws_wafv2_web_acl_association.this,
  ]
}

# What lets an endpoint of the network find the private name. By position, because the ID of a new endpoint is
# not known in the plan.
resource "aws_api_gateway_domain_name_access_association" "this" {
  count = var.private == null ? 0 : length(aws_api_gateway_domain_name.this) * length(var.private.vpc_endpoint_ids)

  access_association_source      = var.private.vpc_endpoint_ids[count.index]
  access_association_source_type = "VPCE"
  domain_name_arn                = aws_api_gateway_domain_name.this[0].arn
  tags                           = var.tags
}
