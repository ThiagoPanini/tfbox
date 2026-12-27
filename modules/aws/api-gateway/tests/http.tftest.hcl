mock_provider "aws" {}

variables {
  name = "shop"
  integrations = {
    site = { http = { url = "https://example.com/{proxy}" } }
  }
  routes = {
    "ANY /docs/{proxy+}" = { integration = "site", authorization = "iam" }
  }
}

run "forwards_a_route_to_a_public_url" {
  command = plan

  assert {
    condition = (
      aws_apigatewayv2_integration.this["ANY /docs/{proxy+}"].integration_type == "HTTP_PROXY" &&
      aws_apigatewayv2_integration.this["ANY /docs/{proxy+}"].integration_method == "ANY" &&
      aws_apigatewayv2_integration.this["ANY /docs/{proxy+}"].integration_uri == "https://example.com/{proxy}"
    )
    error_message = "The integration must forward the request to the URL, with its method."
  }

  assert {
    condition = (
      aws_apigatewayv2_integration.this["ANY /docs/{proxy+}"].connection_type == "INTERNET" &&
      aws_apigatewayv2_integration.this["ANY /docs/{proxy+}"].payload_format_version == "1.0" &&
      aws_apigatewayv2_integration.this["ANY /docs/{proxy+}"].timeout_milliseconds == 30000
    )
    error_message = "A URL must be reached over the internet, in the one format of an HTTP destination, and waited for 30 seconds."
  }

  assert {
    condition     = length(aws_lambda_permission.integration) == 0
    error_message = "Only a function takes a permission."
  }
}

run "refuses_a_url_without_encryption" {
  command = plan

  variables {
    integrations = {
      site = { http = { url = "http://example.com" } }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_an_integration_with_two_destinations" {
  command = plan

  variables {
    integrations = {
      site = {
        http   = { url = "https://example.com" }
        lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" }
      }
    }
  }

  expect_failures = [var.integrations]
}

run "changes_the_request_on_its_way_to_the_destination" {
  command = plan

  variables {
    integrations = {
      site = {
        http = { url = "https://example.com" }
        request_parameters = {
          "overwrite:path"           = "/status"
          "append:header.x-shop"     = "orders"
          "remove:header.x-internal" = "''"
        }
      }
    }
  }

  assert {
    condition = aws_apigatewayv2_integration.this["ANY /docs/{proxy+}"].request_parameters == tomap({
      "overwrite:path"           = "/status"
      "append:header.x-shop"     = "orders"
      "remove:header.x-internal" = "''"
    })
    error_message = "The changes to the request must reach the integration as they are."
  }
}

run "changes_the_request_to_a_function_too" {
  command = plan

  variables {
    integrations = {
      site = {
        lambda             = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" }
        request_parameters = { "append:header.x-shop" = "orders" }
      }
    }
  }

  assert {
    condition     = aws_apigatewayv2_integration.this["ANY /docs/{proxy+}"].request_parameters == tomap({ "append:header.x-shop" = "orders" })
    error_message = "The changes to the request must reach the integration of a function."
  }
}

run "changes_nothing_by_default" {
  command = plan

  assert {
    condition     = length(aws_apigatewayv2_integration.this["ANY /docs/{proxy+}"].request_parameters) == 0 && length(aws_apigatewayv2_integration.this["ANY /docs/{proxy+}"].response_parameters) == 0
    error_message = "Without mappings, the request and the answer must pass as they are."
  }
}

run "changes_the_answer_on_its_way_back" {
  command = plan

  variables {
    integrations = {
      site = {
        http = { url = "https://example.com" }
        response_parameters = {
          "200" = { "append:header.x-shop" = "orders" }
          "404" = { "overwrite:statuscode" = "410", "remove:header.x-internal" = "''" }
        }
      }
    }
  }

  assert {
    condition = {
      for mapping in aws_apigatewayv2_integration.this["ANY /docs/{proxy+}"].response_parameters : mapping.status_code => mapping.mappings
      } == {
      "200" = tomap({ "append:header.x-shop" = "orders" })
      "404" = tomap({ "overwrite:statuscode" = "410", "remove:header.x-internal" = "''" })
    }
    error_message = "Each status code must carry its own changes."
  }
}

run "takes_the_first_and_the_last_status_code" {
  command = plan

  variables {
    integrations = {
      site = {
        http = { url = "https://example.com" }
        response_parameters = {
          "200" = { "append:header.x-shop" = "orders" }
          "599" = { "append:header.x-shop" = "orders" }
        }
      }
    }
  }
}

run "refuses_a_status_code_below_200" {
  command = plan

  variables {
    integrations = {
      site = {
        http                = { url = "https://example.com" }
        response_parameters = { "199" = { "append:header.x-shop" = "orders" } }
      }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_a_status_code_above_599" {
  command = plan

  variables {
    integrations = {
      site = {
        http                = { url = "https://example.com" }
        response_parameters = { "600" = { "append:header.x-shop" = "orders" } }
      }
    }
  }

  expect_failures = [var.integrations]
}

# The provider would send nothing for it, and every plan after would show it again.
run "refuses_a_status_code_without_a_change" {
  command = plan

  variables {
    integrations = {
      site = {
        http                = { url = "https://example.com" }
        response_parameters = { "200" = {} }
      }
    }
  }

  expect_failures = [var.integrations]
}
