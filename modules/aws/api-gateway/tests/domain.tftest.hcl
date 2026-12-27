mock_provider "aws" {}

variables {
  name = "shop"
  integrations = {
    orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
  }
  routes = {
    "GET /orders" = { integration = "orders", authorization = "iam" }
  }
}

run "creates_the_domain_regional_with_tls_1_2_and_maps_the_whole_of_it" {
  command = plan

  variables {
    tags   = { Name = "shop", team = "orders" }
    domain = { name = "api.example.com", certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-2222-3333-4444-555555555555" } }
  }

  override_resource {
    target          = aws_apigatewayv2_domain_name.this
    override_during = plan
    values = {
      id = "api.example.com"
    }
  }

  assert {
    condition = (
      one(aws_apigatewayv2_domain_name.this).domain_name == "api.example.com" &&
      one(one(aws_apigatewayv2_domain_name.this).domain_name_configuration).certificate_arn == "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-2222-3333-4444-555555555555" &&
      one(one(aws_apigatewayv2_domain_name.this).domain_name_configuration).endpoint_type == "REGIONAL" &&
      one(one(aws_apigatewayv2_domain_name.this).domain_name_configuration).security_policy == "TLS_1_2"
    )
    error_message = "The domain must be regional, take TLS 1.2 or later and use the given certificate."
  }

  assert {
    condition     = one(aws_apigatewayv2_domain_name.this).tags == tomap({ Name = "shop", team = "orders" })
    error_message = "The domain must have exactly the given tags."
  }

  assert {
    condition = (
      one(aws_apigatewayv2_api_mapping.this).domain_name == "api.example.com" &&
      one(aws_apigatewayv2_api_mapping.this).stage == "$default" &&
      one(aws_apigatewayv2_api_mapping.this).api_mapping_key == ""
    )
    error_message = "The stage of the API must answer at the whole domain."
  }
}

# A public route would open the API to anyone who has the address that AWS gives it.
run "closes_the_original_address_behind_a_domain" {
  command = plan

  variables {
    domain = { name = "api.example.com" }
  }

  assert {
    condition     = aws_apigatewayv2_api.this.disable_execute_api_endpoint
    error_message = "With a domain, the original address of AWS must be closed."
  }
}

run "keeps_the_original_address_behind_a_domain_when_asked" {
  command = plan

  variables {
    execute_api_endpoint = true
    domain               = { name = "api.example.com" }
  }

  assert {
    condition     = !aws_apigatewayv2_api.this.disable_execute_api_endpoint
    error_message = "The original address of AWS must stay open when asked."
  }
}

run "gives_the_address_of_the_domain_and_its_dns_record" {
  command = plan

  variables {
    domain = { name = "api.example.com", path = "shop/v1", certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-2222-3333-4444-555555555555" } }
  }

  override_resource {
    target          = aws_apigatewayv2_domain_name.this
    override_during = plan
    values = {
      id = "api.example.com"
      domain_name_configuration = {
        target_domain_name = "d-a1b2c3d4e5.execute-api.ca-central-1.amazonaws.com"
        hosted_zone_id     = "Z19DQILCV0OWEC"
      }
    }
  }

  assert {
    condition     = output.url == "https://api.example.com/shop/v1" && output.host == "api.example.com"
    error_message = "The URL and the host must be the ones of the domain, with its path in the URL."
  }

  assert {
    condition     = output.domain_name == "api.example.com"
    error_message = "The domain must be given, for another API to share it."
  }

  assert {
    condition = (
      output.dns_name == "d-a1b2c3d4e5.execute-api.ca-central-1.amazonaws.com" &&
      output.zone_id == "Z19DQILCV0OWEC"
    )
    error_message = "The outputs must give what the alias record of the domain takes."
  }

  assert {
    condition     = one(aws_apigatewayv2_api_mapping.this).api_mapping_key == "shop/v1"
    error_message = "The stage of the API must answer at the path of the domain."
  }
}

# The url of a whole domain has no slash at its end.
run "gives_the_address_of_a_whole_domain" {
  command = plan

  variables {
    domain = { name = "api.example.com" }
  }

  assert {
    condition     = output.url == "https://api.example.com" && output.host == "api.example.com" && output.domain_name == "api.example.com"
    error_message = "The URL, the host and the domain must be the ones of the given domain."
  }
}

# The domain of another API of this module, or one written by hand.
run "maps_the_api_on_a_domain_that_exists" {
  command = plan

  variables {
    domain = { name = "api.example.com", path = "reports" }
  }

  assert {
    condition     = length(aws_apigatewayv2_domain_name.this) == 0 && output.dns_name == null && output.zone_id == null
    error_message = "A domain that exists must not be created, and has no alias record to give."
  }

  assert {
    condition = (
      one(aws_apigatewayv2_api_mapping.this).domain_name == "api.example.com" &&
      one(aws_apigatewayv2_api_mapping.this).api_mapping_key == "reports"
    )
    error_message = "The stage of the API must answer at the path of the domain that exists."
  }

  assert {
    condition     = output.url == "https://api.example.com/reports"
    error_message = "The URL must be the one of the path of the domain."
  }
}

run "has_no_domain_by_default" {
  command = plan

  assert {
    condition     = length(aws_apigatewayv2_domain_name.this) == 0 && length(aws_apigatewayv2_api_mapping.this) == 0
    error_message = "Without a domain, there must be no domain name and no mapping."
  }

  assert {
    condition     = output.domain_name == null && output.dns_name == null && output.zone_id == null
    error_message = "Without a domain, there is no domain and no alias record to give."
  }
}

# A dualstack API behind an IPv4 domain would take no request on IPv6, since the domain closes the other address.
run "gives_the_domain_the_address_types_of_the_api" {
  command = plan

  variables {
    ip_address_type = "dualstack"
    domain          = { name = "api.example.com", certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-2222-3333-4444-555555555555" } }
  }

  assert {
    condition     = one(one(aws_apigatewayv2_domain_name.this).domain_name_configuration).ip_address_type == "dualstack"
    error_message = "The domain must take IPv4 and IPv6 when the API does."
  }
}

# Not in the real apply, as a boundary of security: the truststore is an object of a bucket, and the
# test role reads no object.
run "asks_every_client_for_a_certificate_with_mutual_tls" {
  command = plan

  variables {
    domain = {
      name        = "api.example.com"
      certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-2222-3333-4444-555555555555" }
      mutual_tls = {
        truststore_uri                         = "s3://shop-truststore/truststore.pem"
        truststore_version                     = "3HL4kqtJlcpXrof3rWHXhDEtuLvsG5bv"
        ownership_verification_certificate_arn = "arn:aws:acm:ca-central-1:123456789012:certificate/66666666-7777-8888-9999-000000000000"
      }
    }
  }

  assert {
    condition = (
      one(one(aws_apigatewayv2_domain_name.this).mutual_tls_authentication).truststore_uri == "s3://shop-truststore/truststore.pem" &&
      one(one(aws_apigatewayv2_domain_name.this).mutual_tls_authentication).truststore_version == "3HL4kqtJlcpXrof3rWHXhDEtuLvsG5bv"
    )
    error_message = "The domain must ask every client for a certificate of the truststore."
  }

  assert {
    condition     = one(one(aws_apigatewayv2_domain_name.this).domain_name_configuration).ownership_verification_certificate_arn == "arn:aws:acm:ca-central-1:123456789012:certificate/66666666-7777-8888-9999-000000000000"
    error_message = "The domain must prove its ownership with the given certificate."
  }
}

run "asks_no_certificate_of_clients_by_default" {
  command = plan

  variables {
    domain = { name = "api.example.com", certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-2222-3333-4444-555555555555" } }
  }

  assert {
    condition     = length(aws_apigatewayv2_domain_name.this[0].mutual_tls_authentication) == 0
    error_message = "Without mutual_tls, the domain must ask no certificate of the clients."
  }
}

# Not in the real apply, as a boundary of security: a wildcard domain takes a certificate that ACM
# validated, and the test role asks ACM for none.
run "takes_a_wildcard_domain" {
  command = plan

  variables {
    domain = { name = "*.example.com", certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-2222-3333-4444-555555555555" } }
  }

  assert {
    condition     = one(aws_apigatewayv2_domain_name.this).domain_name == "*.example.com"
    error_message = "The module must take a wildcard domain."
  }
}

run "refuses_a_domain_name_with_capital_letters" {
  command = plan

  variables {
    domain = { name = "API.example.com" }
  }

  expect_failures = [var.domain]
}

run "refuses_a_domain_name_with_a_final_dot" {
  command = plan

  variables {
    domain = { name = "api.example.com." }
  }

  expect_failures = [var.domain]
}

run "refuses_the_url_of_a_domain_in_place_of_its_name" {
  command = plan

  variables {
    domain = { name = "https://api.example.com" }
  }

  expect_failures = [var.domain]
}

# A domain comes from an output or a variable, which may be null.
run "refuses_a_domain_without_a_name" {
  command = plan

  variables {
    domain = { name = null }
  }

  expect_failures = [var.domain]
}

run "refuses_a_path_with_a_slash_at_its_start" {
  command = plan

  variables {
    domain = { name = "api.example.com", path = "/shop" }
  }

  expect_failures = [var.domain]
}

run "refuses_a_path_with_a_slash_at_its_end" {
  command = plan

  variables {
    domain = { name = "api.example.com", path = "shop/" }
  }

  expect_failures = [var.domain]
}

# Mutual TLS is a setting of the domain, which the module only changes when it creates it.
run "refuses_mutual_tls_on_a_domain_that_exists" {
  command = plan

  variables {
    domain = { name = "api.example.com", mutual_tls = { truststore_uri = "s3://shop-truststore/truststore.pem" } }
  }

  expect_failures = [var.domain]
}

# The load-balancer module takes a server certificate of IAM, which a domain of API Gateway does not.
run "refuses_a_certificate_of_iam" {
  command = plan

  variables {
    domain = { name = "api.example.com", certificate = { arn = "arn:aws:iam::123456789012:server-certificate/api" } }
  }

  expect_failures = [var.domain]
}

# A certificate comes from an output, which may be null.
run "refuses_a_certificate_without_an_arn" {
  command = plan

  variables {
    domain = { name = "api.example.com", certificate = { arn = null } }
  }

  expect_failures = [var.domain]
}
