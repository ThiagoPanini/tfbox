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

  mock_resource "aws_api_gateway_usage_plan" {
    defaults = {
      id = "plan01"
    }
  }

  mock_resource "aws_cloudformation_stack" {
    defaults = {
      id      = "stack01"
      outputs = { KeyId = "created01" }
    }
  }
}

variables {
  name = "shop"
  tags = { Name = "shop" }
  integrations = {
    orders = { lambda = { arn = "arn:aws:lambda:ca-central-1:123456789012:function:orders" } }
  }
  routes = {
    "GET /orders" = { integration = "orders", authorization = "public", api_key_required = true }
  }
  usage_plans = {
    free = {
      throttling = { rate_limit = 10, burst_limit = 5 }
      quota      = { limit = 1000, period = "MONTH" }
      clients    = { acme = {}, globex = { enabled = false } }
    }
    pro = { clients = { contoso = { key = { id = "own0001" } } } }
  }
}

run "limits_the_clients_of_each_plan_at_the_stage" {
  command = plan

  assert {
    condition = (
      keys(aws_api_gateway_usage_plan.this) == ["free", "pro"] &&
      aws_api_gateway_usage_plan.this["free"].name == "shop-free" &&
      one(aws_api_gateway_usage_plan.this["free"].api_stages).api_id == "a1b2c3d4e5" &&
      one(aws_api_gateway_usage_plan.this["free"].api_stages).stage == "live" &&
      one(aws_api_gateway_usage_plan.this["free"].throttle_settings).rate_limit == 10 &&
      one(aws_api_gateway_usage_plan.this["free"].throttle_settings).burst_limit == 5 &&
      one(aws_api_gateway_usage_plan.this["free"].quota_settings).limit == 1000 &&
      one(aws_api_gateway_usage_plan.this["free"].quota_settings).period == "MONTH" &&
      length(aws_api_gateway_usage_plan.this["pro"].throttle_settings) == 0 &&
      length(aws_api_gateway_usage_plan.this["pro"].quota_settings) == 0 &&
      aws_api_gateway_usage_plan.this["free"].tags == tomap({ Name = "shop" })
    )
    error_message = "Each plan must be of the stage, with its limit and its quota."
  }

  assert {
    condition     = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/orders"].get.security == [{ api_key = [] }]
    error_message = "A route that asks for a key must say so."
  }
}

run "creates_the_key_of_a_client_outside_of_the_state" {
  command = plan

  assert {
    condition = (
      keys(aws_cloudformation_stack.client) == ["acme", "globex"] &&
      aws_cloudformation_stack.client["acme"].name == "shop-client-acme" &&
      aws_cloudformation_stack.client["acme"].tags == tomap({ Name = "shop" }) &&
      jsondecode(aws_cloudformation_stack.client["globex"].template_body) == {
        Resources = { Key = { Type = "AWS::ApiGateway::ApiKey", Properties = { Name = "shop-globex", Enabled = false, Tags = [{ Key = "Name", Value = "shop" }] } } }
        Outputs   = { KeyId = { Value = { Ref = "Key" } } }
      }
    )
    error_message = "Each client without a key must have a stack of its own, which gives back only the ID."
  }

  assert {
    condition = (
      aws_cloudcontrolapi_resource.client["acme"].type_name == "AWS::ApiGateway::UsagePlanKey" &&
      jsondecode(aws_cloudcontrolapi_resource.client["acme"].desired_state) == { KeyId = "created01", KeyType = "API_KEY", UsagePlanId = "plan01" } &&
      jsondecode(aws_cloudcontrolapi_resource.client["contoso"].desired_state) == { KeyId = "own0001", KeyType = "API_KEY", UsagePlanId = "plan01" } &&
      terraform_data.client_plan["acme"].input == ["plan01", "stack01"] &&
      terraform_data.client_plan["contoso"].input == ["plan01", "own0001"]
    )
    error_message = "Each client must be linked to its plan."
  }

  assert {
    condition     = output.client_key_ids == { acme = "created01", globex = "created01", contoso = "own0001" }
    error_message = "The output must give the ID of the key of each client, and never its value."
  }
}

run "creates_a_key_without_tags" {
  command = plan

  variables {
    tags = {}
  }

  assert {
    condition     = jsondecode(aws_cloudformation_stack.client["acme"].template_body).Resources.Key.Properties == { Name = "shop-acme", Enabled = true }
    error_message = "Without tags, the key must have no empty list of them."
  }
}

run "takes_a_name_with_underscores_when_every_key_exists" {
  command = plan

  variables {
    name        = "my_shop"
    usage_plans = { pro = { clients = { contoso = { key = { id = "own0001" } } } } }
  }

  assert {
    condition     = length(aws_cloudformation_stack.client) == 0 && length(aws_cloudcontrolapi_resource.client) == 1
    error_message = "A key that exists needs no stack."
  }
}

run "takes_the_keys_that_a_contract_asks_for" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = "{\"openapi\":\"3.0.1\",\"paths\":{\"/a\":{\"get\":{\"security\":[{\"api_key\":[]}]}}}}"
    }
  }

  assert {
    condition     = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/a"].get.security == [{ api_key = [] }]
    error_message = "A document may ask for the key itself."
  }
}

run "takes_the_keys_that_the_operations_of_a_contract_ask_for" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = "{\"openapi\":\"3.0.1\",\"paths\":{\"/a\":{\"get\":{\"security\":[]}}}}"
      operations  = { "GET /a" = { api_key_required = true } }
    }
  }

  assert {
    condition     = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/a"].get.security == [{ api_key = [] }]
    error_message = "An operation may be told to ask for the key."
  }
}

# Only what asks for the key counts, not the name of it anywhere in the document.
run "takes_the_keys_of_a_scheme_that_the_document_asks_for_at_its_root" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi    = "3.0.1"
        security   = [{ partner = [] }]
        components = { securitySchemes = { partner = { type = "apiKey", in = "header", name = "X-API-Key" } } }
        paths      = { "/a" = { get = {} } }
      })
    }
  }

  assert {
    condition     = jsondecode(aws_api_gateway_rest_api_put.this.body).paths["/a"].get.security == [{ api_key = [] }]
    error_message = "A scheme of the document that reads x-api-key is the key of a client."
  }
}

run "rejects_plans_for_a_document_that_only_writes_the_name_of_the_key" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi     = jsonencode({ openapi = "3.0.1", info = { title = "a", description = "No api_key, no x-api-key." }, paths = { "/a" = { get = { security = [] } } } })
    }
  }

  expect_failures = [var.usage_plans]
}

run "rejects_plans_behind_an_authorizer_that_reads_the_header_of_the_key" {
  command = plan

  variables {
    routes = {}
    contract = {
      integration = "orders"
      openapi = jsonencode({
        openapi    = "3.0.1"
        components = { securitySchemes = { tenant = { type = "apiKey", in = "header", name = "x-api-key", "x-amazon-apigateway-authtype" = "custom", "x-amazon-apigateway-authorizer" = { type = "request" } } } }
        paths      = { "/a" = { get = { security = [{ tenant = [] }] } } }
      })
    }
  }

  expect_failures = [var.usage_plans]
}

run "rejects_a_client_in_two_plans" {
  command = plan

  variables {
    usage_plans = {
      free = { clients = { acme = {} } }
      pro  = { clients = { acme = {} } }
    }
  }

  expect_failures = [var.usage_plans]
}

run "rejects_plans_without_a_route_that_asks_for_a_key" {
  command = plan

  variables {
    routes = { "GET /orders" = { integration = "orders", authorization = "public" } }
  }

  expect_failures = [var.usage_plans]
}

run "rejects_suspending_a_key_that_exists" {
  command = plan

  variables {
    usage_plans = { pro = { clients = { contoso = { key = { id = "own0001" }, enabled = false } } } }
  }

  expect_failures = [var.usage_plans]
}

run "rejects_a_name_that_no_stack_takes" {
  command = plan

  variables {
    name = "my_shop"
  }

  expect_failures = [var.usage_plans]
}

# The name of the stack is <name>-client-<client>, and CloudFormation takes 128 characters.
run "takes_a_client_of_116_characters_in_an_api_of_4" {
  command = plan

  variables {
    usage_plans = {
      free = { clients = { "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc" = {} } }
    }
  }

  assert {
    condition     = one([for stack in aws_cloudformation_stack.client : length(stack.name)]) == 128
    error_message = "The stack of the longest client must take the longest name that CloudFormation does."
  }
}

run "rejects_a_client_too_long_for_its_stack" {
  command = plan

  variables {
    usage_plans = {
      free = { clients = { "ccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc" = {} } }
    }
  }

  expect_failures = [var.usage_plans]
}

run "rejects_a_client_that_no_stack_takes" {
  command = plan

  variables {
    usage_plans = { free = { clients = { "acme_corp" = {} } } }
  }

  expect_failures = [var.usage_plans]
}

run "takes_any_name_for_a_client_whose_key_exists" {
  command = plan

  variables {
    usage_plans = { pro = { clients = { "Acme Corp." = { key = { id = "own0001" } } } } }
  }

  assert {
    condition     = output.client_key_ids == { "Acme Corp." = "own0001" }
    error_message = "A client without a stack may have any name."
  }
}

run "rejects_a_key_of_two_clients" {
  command = plan

  variables {
    usage_plans = {
      free = { clients = { acme = { key = { id = "own0001" } } } }
      pro  = { clients = { globex = { key = { id = "own0001" } } } }
    }
  }

  expect_failures = [var.usage_plans]
}

run "rejects_a_key_without_an_id" {
  command = plan

  variables {
    usage_plans = { pro = { clients = { contoso = { key = { id = null } } } } }
  }

  expect_failures = [var.usage_plans]
}

run "rejects_a_plan_with_a_rate_of_zero" {
  command = plan

  variables {
    usage_plans = { free = { throttling = { rate_limit = 0, burst_limit = 5 } } }
  }

  expect_failures = [var.usage_plans]
}

run "rejects_a_plan_with_a_burst_of_zero" {
  command = plan

  variables {
    usage_plans = { free = { throttling = { rate_limit = 10, burst_limit = 0 } } }
  }

  expect_failures = [var.usage_plans]
}

run "rejects_a_quota_of_zero" {
  command = plan

  variables {
    usage_plans = { free = { quota = { limit = 0, period = "DAY" } } }
  }

  expect_failures = [var.usage_plans]
}

run "rejects_a_period_that_aws_does_not_have" {
  command = plan

  variables {
    usage_plans = { free = { quota = { limit = 1000, period = "YEAR" } } }
  }

  expect_failures = [var.usage_plans]
}

run "takes_a_quota_by_day_and_by_week" {
  command = plan

  variables {
    usage_plans = {
      daily  = { quota = { limit = 1, period = "DAY" } }
      weekly = { quota = { limit = 1, period = "WEEK" } }
    }
  }

  assert {
    condition = (
      one(aws_api_gateway_usage_plan.this["daily"].quota_settings).period == "DAY" &&
      one(aws_api_gateway_usage_plan.this["weekly"].quota_settings).period == "WEEK"
    )
    error_message = "A quota may be of a day or of a week."
  }
}
