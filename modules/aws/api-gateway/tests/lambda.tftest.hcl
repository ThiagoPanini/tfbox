mock_provider "aws" {}

variables {
  name = "shop"
  integrations = {
    orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
    live   = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders:live" } }
  }
  routes = {
    "GET /orders"  = { integration = "orders", authorization = "iam" }
    "POST /orders" = { integration = "orders", authorization = "iam" }
    "GET /live"    = { integration = "live", authorization = "iam" }
  }
}

run "lets_the_api_invoke_each_named_function_once" {
  command = plan

  override_resource {
    target          = aws_apigatewayv2_api.this
    override_during = plan
    values = {
      id            = "a1b2c3d4e5"
      execution_arn = "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5"
    }
  }

  assert {
    condition     = tolist(keys(aws_lambda_permission.integration)) == tolist(["live", "orders"])
    error_message = "There must be one permission for each named integration, and not one for each route."
  }

  assert {
    condition = (
      aws_lambda_permission.integration["orders"].action == "lambda:InvokeFunction" &&
      aws_lambda_permission.integration["orders"].principal == "apigateway.amazonaws.com"
    )
    error_message = "Only API Gateway must be let invoke the function."
  }

  assert {
    condition     = aws_lambda_permission.integration["orders"].source_arn == "arn:aws:execute-api:ca-central-1:123456789012:a1b2c3d4e5/*/*"
    error_message = "Only this API must be let invoke the function."
  }

  assert {
    condition     = aws_lambda_permission.integration["orders"].statement_id == "shop-a1b2c3d4e5-integration-orders"
    error_message = "The statement must be named after the API and the integration."
  }

  assert {
    condition = (
      aws_lambda_permission.integration["orders"].function_name == "arn:aws:lambda:ca-central-1:123456789012:function:orders" &&
      aws_lambda_permission.integration["orders"].qualifier == null
    )
    error_message = "A function without an alias must be permitted whole."
  }

  assert {
    condition = (
      aws_lambda_permission.integration["live"].function_name == "arn:aws:lambda:ca-central-1:123456789012:function:orders" &&
      aws_lambda_permission.integration["live"].qualifier == "live"
    )
    error_message = "The ARN of an alias must be split in the function and the qualifier."
  }

  assert {
    condition     = aws_apigatewayv2_integration.this["GET /live"].integration_uri == "arn:aws:lambda:ca-central-1:123456789012:function:orders:live"
    error_message = "The integration must invoke the alias."
  }
}

run "permits_a_version_by_its_qualifier" {
  command = plan

  variables {
    integrations = {
      orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders:3" } }
      live   = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders:12" } }
    }
  }

  assert {
    condition = (
      aws_lambda_permission.integration["orders"].qualifier == "3" &&
      aws_lambda_permission.integration["live"].qualifier == "12"
    )
    error_message = "A version must be permitted by its qualifier."
  }
}

run "writes_no_permission_when_asked" {
  command = plan

  variables {
    integrations = {
      orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders", permission = false } }
      live   = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders:live" } }
    }
  }

  assert {
    condition     = tolist(keys(aws_lambda_permission.integration)) == tolist(["live"])
    error_message = "An integration with permission = false must have no permission."
  }

  assert {
    condition     = aws_apigatewayv2_integration.this["GET /orders"].integration_uri == "arn:aws:lambda:ca-central-1:123456789012:function:orders"
    error_message = "The function must still be the destination of its routes."
  }
}

# The whole lambda-function module goes in `lambda`: what the module does not take is left out.
run "warns_when_the_function_may_run_longer_than_the_api_waits" {
  command = plan

  variables {
    integrations = {
      orders = {
        lambda = {
          name     = "orders"
          arn      = "arn:aws:lambda:ca-central-1:123456789012:function:orders"
          role_arn = "arn:aws:iam::123456789012:role/orders"
          timeout  = 60
        }
      }
      live = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders:live" } }
    }
  }

  expect_failures = [check.function_timeout]
}

run "does_not_warn_when_the_api_waits_for_the_whole_function" {
  command = plan

  variables {
    integrations = {
      orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders", timeout = 30 } }
      live   = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders:live", timeout = 5 }, timeout_in_seconds = 5 }
    }
  }
}

run "refuses_a_key_with_other_characters" {
  command = plan

  variables {
    integrations = {
      "orders.v1" = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
    }
    routes = {
      "GET /orders" = { integration = "orders.v1", authorization = "iam" }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_an_integration_without_a_destination" {
  command = plan

  variables {
    integrations = {
      orders = {}
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_an_arn_that_is_not_of_a_function" {
  command = plan

  variables {
    integrations = {
      orders = { lambda = { arn = "arn:aws:iam::123456789012:role/orders" } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_a_timeout_of_more_than_30_seconds" {
  command = plan

  variables {
    integrations = {
      orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" }, timeout_in_seconds = 31 }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_a_timeout_of_less_than_50_milliseconds" {
  command = plan

  variables {
    integrations = {
      orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" }, timeout_in_seconds = 0.049 }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.integrations]
}

run "refuses_a_timeout_with_a_fraction_of_a_millisecond" {
  command = plan

  variables {
    integrations = {
      orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" }, timeout_in_seconds = 0.0505 }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.integrations]
}

run "takes_a_key_that_fills_the_statement_id" {
  command = plan

  variables {
    name = "shop"
    integrations = {
      "orders-01234567890123456789012345678901234567890123456789012345678901234" = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
    }
    routes = {
      "GET /orders" = { integration = "orders-01234567890123456789012345678901234567890123456789012345678901234", authorization = "iam" }
    }
  }
}

run "refuses_a_key_that_overflows_the_statement_id" {
  command = plan

  variables {
    name = "shop"
    integrations = {
      "orders-012345678901234567890123456789012345678901234567890123456789012345" = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
    }
    routes = {
      "GET /orders" = { integration = "orders-012345678901234567890123456789012345678901234567890123456789012345", authorization = "iam" }
    }
  }

  expect_failures = [var.integrations]
}

# AWS takes no permission for it, and would only say so at the apply.
run "refuses_the_arn_of_latest_by_name" {
  command = plan

  variables {
    integrations = {
      orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders:$LATEST" } }
    }
    routes = {
      "GET /orders" = { integration = "orders", authorization = "iam" }
    }
  }

  expect_failures = [var.integrations]
}
