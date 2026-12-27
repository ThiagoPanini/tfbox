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

run "creates_an_http_api_with_exactly_the_given_name" {
  command = plan

  assert {
    condition     = aws_apigatewayv2_api.this.name == "shop" && aws_apigatewayv2_api.this.protocol_type == "HTTP"
    error_message = "The API must be an HTTP API with exactly the given name."
  }

  assert {
    condition     = aws_apigatewayv2_api.this.description == "" && length(aws_apigatewayv2_api.this.tags) == 0
    error_message = "The API must have no description and no tags by default."
  }

  assert {
    condition     = aws_apigatewayv2_api.this.ip_address_type == "ipv4"
    error_message = "The API must take only IPv4 by default."
  }

  assert {
    condition     = aws_apigatewayv2_api.this.disable_execute_api_endpoint == false
    error_message = "The original address of AWS must stay open by default."
  }
}

run "gives_the_api_its_description_address_types_and_tags" {
  command = plan

  variables {
    description     = "Orders of the shop"
    ip_address_type = "dualstack"
    tags            = { Name = "shop", team = "orders" }
  }

  assert {
    condition     = aws_apigatewayv2_api.this.description == "Orders of the shop"
    error_message = "The API must have the given description."
  }

  assert {
    condition     = aws_apigatewayv2_api.this.ip_address_type == "dualstack"
    error_message = "The API must take IPv4 and IPv6 when asked."
  }

  assert {
    condition     = aws_apigatewayv2_api.this.tags == tomap({ Name = "shop", team = "orders" })
    error_message = "The API must have exactly the given tags."
  }

  assert {
    condition = (
      aws_apigatewayv2_stage.this.tags == tomap({ Name = "shop", team = "orders" }) &&
      one(aws_cloudwatch_log_group.this).tags == tomap({ Name = "shop", team = "orders" })
    )
    error_message = "The stage and the log group must have exactly the given tags."
  }
}

run "closes_the_original_address_when_asked" {
  command = plan

  variables {
    execute_api_endpoint = false
  }

  assert {
    condition     = aws_apigatewayv2_api.this.disable_execute_api_endpoint
    error_message = "The original address of AWS must be closed."
  }
}

run "keeps_the_original_address_when_asked" {
  command = plan

  variables {
    execute_api_endpoint = true
  }

  assert {
    condition     = !aws_apigatewayv2_api.this.disable_execute_api_endpoint
    error_message = "The original address of AWS must stay open."
  }
}

run "gives_the_addresses_and_identifiers_of_the_api" {
  command = plan

  override_resource {
    target          = aws_apigatewayv2_api.this
    override_during = plan
    values = {
      id            = "a1b2c3d4e5"
      arn           = "arn:aws:apigateway:ca-central-1::/apis/a1b2c3d4e5"
      execution_arn = "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5"
      api_endpoint  = "https://a1b2c3d4e5.execute-api.ca-central-1.amazonaws.com"
    }
  }

  override_resource {
    target          = aws_cloudwatch_log_group.this
    override_during = plan
    values = {
      arn = "arn:aws:logs:ca-central-1:123456789012:log-group:/aws/apigateway/shop"
    }
  }

  assert {
    condition = (
      output.name == "shop" &&
      output.id == "a1b2c3d4e5" &&
      output.arn == "arn:aws:apigateway:ca-central-1::/apis/a1b2c3d4e5" &&
      output.execution_arn == "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5"
    )
    error_message = "The outputs must identify the API."
  }

  assert {
    condition = (
      output.url == "https://a1b2c3d4e5.execute-api.ca-central-1.amazonaws.com" &&
      output.host == "a1b2c3d4e5.execute-api.ca-central-1.amazonaws.com"
    )
    error_message = "The URL and the host must be the ones of AWS."
  }

  assert {
    condition     = output.stage_name == "$default"
    error_message = "The stage name must be the one a mapping of a domain asks for."
  }

  assert {
    condition = (
      output.log_group_name == "/aws/apigateway/shop" &&
      output.log_group_arn == "arn:aws:logs:ca-central-1:123456789012:log-group:/aws/apigateway/shop"
    )
    error_message = "The outputs must point to the log group."
  }
}

run "gives_no_log_group_when_the_logs_are_off" {
  command = plan

  variables {
    access_logs = { enabled = false }
  }

  assert {
    condition     = output.log_group_name == null && output.log_group_arn == null
    error_message = "Without logs, there must be no log group to point to."
  }
}

run "takes_a_name_of_64_characters" {
  command = plan

  variables {
    name = "shop-0123456789_0123456789_0123456789_0123456789_0123456789-ABCD"
  }
}

run "refuses_a_name_with_other_characters" {
  command = plan

  variables {
    name = "shop.api"
  }

  expect_failures = [var.name]
}

run "refuses_a_name_of_65_characters" {
  command = plan

  variables {
    name = "shop-0123456789_0123456789_0123456789_0123456789_0123456789-ABCDE"
  }

  expect_failures = [var.name]
}

run "refuses_an_address_type_that_apis_do_not_have" {
  command = plan

  variables {
    ip_address_type = "ipv6"
  }

  expect_failures = [var.ip_address_type]
}
