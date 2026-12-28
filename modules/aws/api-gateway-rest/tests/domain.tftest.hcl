mock_provider "aws" {
  override_during = plan

  mock_resource "aws_api_gateway_rest_api" {
    defaults = {
      id            = "a1b2c3d4e5"
      region        = "ca-central-1"
      execution_arn = "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5"
    }
  }

  mock_resource "aws_cloudwatch_log_group" {
    defaults = {
      arn = "arn:aws:logs:ca-central-1:123456789012:log-group:/aws/apigateway/shop"
    }
  }

  mock_resource "aws_api_gateway_domain_name" {
    defaults = {
      arn                  = "arn:aws:apigateway:ca-central-1:123456789012:/domainnames/shop.example.com+abc123"
      domain_name_id       = "abc123"
      regional_domain_name = "d-xyz.execute-api.ca-central-1.amazonaws.com"
      regional_zone_id     = "Z1234567890"
    }
  }

  mock_resource "aws_api_gateway_stage" {
    defaults = {
      arn = "arn:aws:apigateway:ca-central-1::/restapis/a1b2c3d4e5/stages/live"
    }
  }
}

variables {
  name = "shop"
  integrations = {
    orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
  }
  routes = {
    "GET /orders" = { integration = "orders", authorization = "iam" }
  }
}

run "answers_at_a_domain_of_its_own" {
  command = plan

  variables {
    domain = { name = "shop.example.com", path = "shop/v1", certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/1" } }
  }

  assert {
    condition = (
      aws_api_gateway_domain_name.this[0].domain_name == "shop.example.com" &&
      aws_api_gateway_domain_name.this[0].regional_certificate_arn == "arn:aws:acm:ca-central-1:123456789012:certificate/1" &&
      aws_api_gateway_domain_name.this[0].security_policy == "TLS_1_2" &&
      aws_api_gateway_domain_name.this[0].endpoint_configuration[0].types == tolist(["REGIONAL"]) &&
      aws_api_gateway_domain_name.this[0].endpoint_configuration[0].ip_address_type == "ipv4" &&
      length(aws_api_gateway_domain_name.this[0].mutual_tls_authentication) == 0
    )
    error_message = "The module must create a regional domain with TLS 1.2."
  }

  assert {
    condition = (
      aws_apigatewayv2_api_mapping.this[0].api_id == "a1b2c3d4e5" &&
      aws_apigatewayv2_api_mapping.this[0].domain_name == "shop.example.com" &&
      aws_apigatewayv2_api_mapping.this[0].stage == "live" &&
      aws_apigatewayv2_api_mapping.this[0].api_mapping_key == "shop/v1" &&
      length(aws_api_gateway_base_path_mapping.private) == 0 &&
      length(aws_api_gateway_domain_name_access_association.this) == 0
    )
    error_message = "The path of the domain must lead to the stage."
  }

  assert {
    condition = (
      aws_api_gateway_rest_api.this.disable_execute_api_endpoint &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).servers[0]["x-amazon-apigateway-endpoint-configuration"].disableExecuteApiEndpoint &&
      output.url == "https://shop.example.com/shop/v1" &&
      output.host == "shop.example.com" &&
      output.domain_name == "shop.example.com" &&
      output.domain_id == null &&
      output.dns_name == "d-xyz.execute-api.ca-central-1.amazonaws.com" &&
      output.zone_id == "Z1234567890"
    )
    error_message = "With a domain, the address of AWS must close, and the outputs be the ones of the domain."
  }
}

run "takes_another_security_policy" {
  command = plan

  variables {
    execute_api_endpoint = true
    ip_address_type      = "dualstack"
    domain = {
      name            = "shop.example.com"
      certificate     = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/1" }
      security_policy = "SecurityPolicy_TLS13_1_3_2025_09"
    }
  }

  assert {
    condition = (
      aws_api_gateway_domain_name.this[0].security_policy == "SecurityPolicy_TLS13_1_3_2025_09" &&
      aws_api_gateway_domain_name.this[0].endpoint_access_mode == "BASIC" &&
      aws_api_gateway_domain_name.this[0].endpoint_configuration[0].ip_address_type == "dualstack" &&
      aws_api_gateway_rest_api.this.disable_execute_api_endpoint == false &&
      output.url == "https://shop.example.com"
    )
    error_message = "The domain must take what was asked, and keep the address of AWS open when told."
  }
}

# mutual_tls is left out of the apply of the examples as a security boundary: the test role reads no object of a
# bucket, where the truststore is.
run "asks_every_client_for_a_certificate" {
  command = plan

  variables {
    domain = {
      name        = "shop.example.com"
      certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/1" }
      mutual_tls = {
        truststore_uri                         = "s3://trust/roots.pem"
        truststore_version                     = "v1"
        ownership_verification_certificate_arn = "arn:aws:acm:ca-central-1:123456789012:certificate/2"
      }
    }
  }

  assert {
    condition = (
      aws_api_gateway_domain_name.this[0].mutual_tls_authentication[0].truststore_uri == "s3://trust/roots.pem" &&
      aws_api_gateway_domain_name.this[0].mutual_tls_authentication[0].truststore_version == "v1" &&
      aws_api_gateway_domain_name.this[0].ownership_verification_certificate_arn == "arn:aws:acm:ca-central-1:123456789012:certificate/2"
    )
    error_message = "The domain must ask for the certificate of the clients."
  }
}

# A name with "*" is left out of the apply of the examples: its certificate must be validated, which takes a
# registered domain.
run "answers_at_every_name_below_a_domain" {
  command = plan

  variables {
    domain = { name = "*.shop.example.com", certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/1" } }
  }

  assert {
    condition     = aws_api_gateway_domain_name.this[0].domain_name == "*.shop.example.com" && output.domain_name == "*.shop.example.com"
    error_message = "A public domain must take a name with \"*\"."
  }
}

run "maps_the_api_to_a_domain_that_exists" {
  command = plan

  variables {
    domain = { name = "api.example.com", path = "shop" }
  }

  assert {
    condition = (
      length(aws_api_gateway_domain_name.this) == 0 &&
      aws_apigatewayv2_api_mapping.this[0].domain_name == "api.example.com" &&
      output.url == "https://api.example.com/shop" &&
      output.dns_name == null &&
      output.zone_id == null &&
      output.domain_id == null
    )
    error_message = "Without a certificate, the module must only map the API."
  }
}

run "answers_only_through_the_endpoints_of_a_network" {
  command = plan

  variables {
    private = { vpc_endpoint_ids = ["vpce-1", "vpce-2"] }
  }

  assert {
    condition = (
      aws_api_gateway_rest_api.this.endpoint_configuration[0].types == tolist(["PRIVATE"]) &&
      aws_api_gateway_rest_api.this.endpoint_configuration[0].ip_address_type == "dualstack" &&
      aws_api_gateway_rest_api.this.endpoint_configuration[0].vpc_endpoint_ids == toset(["vpce-1", "vpce-2"]) &&
      jsondecode(aws_api_gateway_rest_api_put.this.body).servers[0]["x-amazon-apigateway-endpoint-configuration"].vpcEndpointIds == ["vpce-1", "vpce-2"]
    )
    error_message = "A private API must be of the endpoints."
  }

  assert {
    condition = jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-policy"] == {
      Version = "2012-10-17"
      Statement = [{
        Effect    = "Allow"
        Principal = "*"
        Action    = "execute-api:Invoke"
        Resource  = "execute-api:/*"
        Condition = { StringEquals = { "aws:SourceVpce" = ["vpce-1", "vpce-2"] } }
      }]
    }
    error_message = "A private API must refuse what does not come from its endpoints."
  }

  assert {
    condition     = output.url == "https://a1b2c3d4e5-vpce-1.execute-api.ca-central-1.amazonaws.com/live" && output.host == "a1b2c3d4e5-vpce-1.execute-api.ca-central-1.amazonaws.com"
    error_message = "The address of a private API must go through an endpoint."
  }
}

run "takes_the_policy_of_the_caller" {
  command = plan

  variables {
    private = { vpc_endpoint_ids = ["vpce-1"] }
    policy  = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }

  assert {
    condition     = jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-policy"] == { Version = "2012-10-17", Statement = [] }
    error_message = "The policy of the caller must replace the one of the module."
  }
}

run "takes_a_policy_in_a_public_api" {
  command = plan

  variables {
    policy = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }

  assert {
    condition     = jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-policy"] == { Version = "2012-10-17", Statement = [] }
    error_message = "A public API may have a policy too."
  }
}

run "answers_at_a_private_name" {
  command = plan

  variables {
    private = { vpc_endpoint_ids = ["vpce-1", "vpce-2"] }
    domain  = { name = "shop.internal.example.com", path = "shop", certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/1" } }
  }

  assert {
    condition = (
      aws_api_gateway_domain_name.this[0].certificate_arn == "arn:aws:acm:ca-central-1:123456789012:certificate/1" &&
      aws_api_gateway_domain_name.this[0].endpoint_configuration[0].types == tolist(["PRIVATE"]) &&
      aws_api_gateway_domain_name.this[0].endpoint_configuration[0].ip_address_type == "dualstack" &&
      jsondecode(aws_api_gateway_domain_name.this[0].policy).Statement[0].Condition.StringEquals["aws:SourceVpce"] == ["vpce-1", "vpce-2"]
    )
    error_message = "A private name must let in the endpoints."
  }

  assert {
    condition = (
      aws_api_gateway_base_path_mapping.private[0].domain_name == "shop.internal.example.com" &&
      aws_api_gateway_base_path_mapping.private[0].domain_name_id == "abc123" &&
      aws_api_gateway_base_path_mapping.private[0].base_path == "shop" &&
      aws_api_gateway_base_path_mapping.private[0].stage_name == "live" &&
      length(aws_apigatewayv2_api_mapping.this) == 0
    )
    error_message = "A private name takes the mapping of its ID."
  }

  assert {
    condition = (
      length(aws_api_gateway_domain_name_access_association.this) == 2 &&
      aws_api_gateway_domain_name_access_association.this[1].access_association_source == "vpce-2" &&
      aws_api_gateway_domain_name_access_association.this[1].access_association_source_type == "VPCE" &&
      aws_api_gateway_domain_name_access_association.this[1].domain_name_arn == "arn:aws:apigateway:ca-central-1:123456789012:/domainnames/shop.example.com+abc123"
    )
    error_message = "Each endpoint must be able to find the name."
  }

  assert {
    condition = (
      output.domain_id == "abc123" &&
      output.dns_name == null &&
      output.zone_id == null &&
      output.url == "https://shop.internal.example.com/shop"
    )
    error_message = "The record of a private name points to the endpoint, not to the domain."
  }
}

run "maps_a_private_api_to_a_private_name_that_exists" {
  command = plan

  variables {
    private = { vpc_endpoint_ids = ["vpce-1"] }
    domain  = { name = "shop.internal.example.com", id = "other9" }
  }

  assert {
    condition = (
      length(aws_api_gateway_domain_name.this) == 0 &&
      length(aws_api_gateway_domain_name_access_association.this) == 0 &&
      aws_api_gateway_base_path_mapping.private[0].domain_name_id == "other9" &&
      aws_api_gateway_base_path_mapping.private[0].base_path == null &&
      output.domain_id == "other9"
    )
    error_message = "A private name that exists takes the mapping by its ID."
  }
}

run "puts_a_web_acl_in_front_of_the_stage" {
  command = plan

  variables {
    web_acl = { arn = "arn:aws:wafv2:ca-central-1:123456789012:regional/webacl/shop/1" }
  }

  assert {
    condition = (
      aws_wafv2_web_acl_association.this[0].resource_arn == "arn:aws:apigateway:ca-central-1::/restapis/a1b2c3d4e5/stages/live" &&
      aws_wafv2_web_acl_association.this[0].web_acl_arn == "arn:aws:wafv2:ca-central-1:123456789012:regional/webacl/shop/1"
    )
    error_message = "The web ACL must check every request to the stage."
  }
}

run "has_no_domain_policy_nor_web_acl_by_default" {
  command = plan

  assert {
    condition = (
      length(aws_api_gateway_domain_name.this) == 0 &&
      length(aws_apigatewayv2_api_mapping.this) == 0 &&
      length(aws_api_gateway_base_path_mapping.private) == 0 &&
      length(aws_wafv2_web_acl_association.this) == 0 &&
      !can(jsondecode(aws_api_gateway_rest_api_put.this.body)["x-amazon-apigateway-policy"])
    )
    error_message = "Nothing must exist that was not asked."
  }
}

run "rejects_mutual_tls_on_a_private_name" {
  command = plan

  variables {
    private = { vpc_endpoint_ids = ["vpce-1"] }
    domain = {
      name        = "shop.internal.example.com"
      certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/1" }
      mutual_tls  = { truststore_uri = "s3://trust/roots.pem" }
    }
  }

  expect_failures = [var.domain]
}

run "rejects_a_private_name_with_a_wildcard" {
  command = plan

  variables {
    private = { vpc_endpoint_ids = ["vpce-1"] }
    domain  = { name = "*.internal.example.com", certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/1" } }
  }

  expect_failures = [var.domain]
}

run "rejects_two_levels_of_path_on_a_private_name" {
  command = plan

  variables {
    private = { vpc_endpoint_ids = ["vpce-1"] }
    domain  = { name = "shop.internal.example.com", path = "shop/v1", certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/1" } }
  }

  expect_failures = [var.domain]
}

run "rejects_a_private_name_that_exists_without_its_id" {
  command = plan

  variables {
    private = { vpc_endpoint_ids = ["vpce-1"] }
    domain  = { name = "shop.internal.example.com" }
  }

  expect_failures = [var.domain]
}

run "rejects_a_domain_name_with_capital_letters" {
  command = plan

  variables {
    domain = { name = "Shop.example.com" }
  }

  expect_failures = [var.domain]
}

run "rejects_a_domain_without_a_name" {
  command = plan

  variables {
    domain = { name = null }
  }

  expect_failures = [var.domain]
}

run "rejects_a_path_with_a_slash_at_its_start" {
  command = plan

  variables {
    domain = { name = "api.example.com", path = "/shop" }
  }

  expect_failures = [var.domain]
}

run "rejects_a_path_with_a_slash_at_its_end" {
  command = plan

  variables {
    domain = { name = "api.example.com", path = "shop/" }
  }

  expect_failures = [var.domain]
}

run "rejects_mutual_tls_on_a_domain_that_exists" {
  command = plan

  variables {
    domain = { name = "api.example.com", mutual_tls = { truststore_uri = "s3://trust/roots.pem" } }
  }

  expect_failures = [var.domain]
}

run "rejects_a_certificate_of_iam" {
  command = plan

  variables {
    domain = { name = "api.example.com", certificate = { arn = "arn:aws:iam::123456789012:server-certificate/shop" } }
  }

  expect_failures = [var.domain]
}

run "rejects_tls_1_0" {
  command = plan

  variables {
    domain = { name = "api.example.com", certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/1" }, security_policy = "TLS_1_0" }
  }

  expect_failures = [var.domain]
}

run "rejects_mutual_tls_with_another_security_policy" {
  command = plan

  variables {
    domain = {
      name            = "api.example.com"
      certificate     = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/1" }
      security_policy = "SecurityPolicy_TLS13_1_3_2025_09"
      mutual_tls      = { truststore_uri = "s3://trust/roots.pem" }
    }
  }

  expect_failures = [var.domain]
}

run "rejects_two_levels_of_path_with_another_security_policy" {
  command = plan

  variables {
    domain = {
      name            = "api.example.com"
      path            = "shop/v1"
      certificate     = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/1" }
      security_policy = "SecurityPolicy_TLS13_1_3_2025_09"
    }
  }

  expect_failures = [var.domain]
}

run "rejects_a_security_policy_for_a_domain_that_exists" {
  command = plan

  variables {
    domain = { name = "api.example.com", security_policy = "SecurityPolicy_TLS13_1_3_2025_09" }
  }

  expect_failures = [var.domain]
}

run "rejects_the_id_of_a_public_domain" {
  command = plan

  variables {
    domain = { name = "api.example.com", id = "abc123" }
  }

  expect_failures = [var.domain]
}

run "rejects_the_id_of_a_domain_that_the_module_creates" {
  command = plan

  variables {
    private = { vpc_endpoint_ids = ["vpce-1"] }
    domain  = { name = "shop.internal.example.com", id = "abc123", certificate = { arn = "arn:aws:acm:ca-central-1:123456789012:certificate/1" } }
  }

  expect_failures = [var.domain]
}

run "rejects_a_private_api_without_endpoints" {
  command = plan

  variables {
    private = { vpc_endpoint_ids = [] }
  }

  expect_failures = [var.private]
}

run "rejects_what_is_not_an_endpoint" {
  command = plan

  variables {
    private = { vpc_endpoint_ids = ["vpc-0123456789abcdef0"] }
  }

  expect_failures = [var.private]
}

run "rejects_a_private_api_without_a_list_of_endpoints" {
  command = plan

  variables {
    private = { vpc_endpoint_ids = null }
  }

  expect_failures = [var.private]
}

run "rejects_addresses_that_aws_does_not_take" {
  command = plan

  variables {
    ip_address_type = "ipv6"
  }

  expect_failures = [var.ip_address_type]
}

run "rejects_the_web_acl_of_a_distribution" {
  command = plan

  variables {
    web_acl = { arn = "arn:aws:wafv2:us-east-1:123456789012:global/webacl/shop/1" }
  }

  expect_failures = [var.web_acl]
}

run "rejects_a_web_acl_without_an_arn" {
  command = plan

  variables {
    web_acl = { arn = null }
  }

  expect_failures = [var.web_acl]
}
