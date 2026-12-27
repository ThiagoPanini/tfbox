resource "aws_apigatewayv2_domain_name" "this" {
  count = var.domain == null ? 0 : var.domain.certificate == null ? 0 : 1

  domain_name = var.domain.name

  domain_name_configuration {
    certificate_arn = var.domain.certificate.arn
    endpoint_type   = "REGIONAL"
    security_policy = "TLS_1_2"
    # Behind the domain, the API is only reached on the IP addresses of the domain.
    ip_address_type                        = var.ip_address_type
    ownership_verification_certificate_arn = var.domain.mutual_tls == null ? null : var.domain.mutual_tls.ownership_verification_certificate_arn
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

resource "aws_apigatewayv2_api_mapping" "this" {
  count = var.domain == null ? 0 : 1

  api_id          = aws_apigatewayv2_api.this.id
  domain_name     = local.domain_name
  stage           = aws_apigatewayv2_stage.this.name
  api_mapping_key = var.domain.path

  # AWS deletes no stage that a domain is mapped to. So the mapping goes before a recreated stage, and
  # comes back after it, as the stage does when the logs are turned on or off.
  lifecycle {
    replace_triggered_by = [terraform_data.access_logs]
  }
}
