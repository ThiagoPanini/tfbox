locals {
  # Written here so that the plan does not ask AWS for it.
  usage_plan_key_schema = jsonencode({
    typeName             = "AWS::ApiGateway::UsagePlanKey"
    description          = "Link of a client to a usage plan"
    additionalProperties = false
    properties           = { for name in ["Id", "KeyId", "KeyType", "UsagePlanId"] : name => { type = "string" } }
    required             = ["KeyId", "KeyType", "UsagePlanId"]
    createOnlyProperties = ["/properties/KeyId", "/properties/KeyType", "/properties/UsagePlanId"]
    readOnlyProperties   = ["/properties/Id"]
    primaryIdentifier    = ["/properties/Id"]
  })
}

resource "aws_api_gateway_usage_plan" "this" {
  for_each = var.usage_plans

  name = "${var.name}-${each.key}"

  api_stages {
    api_id = aws_api_gateway_rest_api.this.id
    stage  = aws_api_gateway_stage.this.stage_name
  }

  dynamic "throttle_settings" {
    for_each = each.value.throttling[*]

    content {
      rate_limit  = throttle_settings.value.rate_limit
      burst_limit = throttle_settings.value.burst_limit
    }
  }

  dynamic "quota_settings" {
    for_each = each.value.quota[*]

    content {
      limit  = quota_settings.value.limit
      period = quota_settings.value.period
    }
  }

  tags = var.tags
}

# The provider keeps the value of a key in the state, and a stack gives back only its ID. One stack for each
# client, so that its key leaves only after its link, and that a new client changes nothing of the others.
resource "aws_cloudformation_stack" "client" {
  for_each = { for client, own in local.clients : client => own if own.key == null }

  name = "${var.name}-client-${each.key}"
  template_body = jsonencode({
    Resources = { Key = { Type = "AWS::ApiGateway::ApiKey", Properties = merge(
      { Name = "${var.name}-${each.key}", Enabled = each.value.enabled },
      # The tags of a stack do not reach every resource in it.
      { for name in ["Tags"] : name => [for key, value in var.tags : { Key = key, Value = value }] if length(var.tags) > 0 },
    ) } }
    Outputs = { KeyId = { Value = { Ref = "Key" } } }
  })
  tags = var.tags
}

# What a link is of: its usage plan, and the stack of its key or the given key. A stack keeps its ID in an update, and
# has another when it is replaced, also under the same name.
resource "terraform_data" "client_plan" {
  for_each = local.clients

  input = [
    aws_api_gateway_usage_plan.this[each.value.plan].id,
    each.value.key == null ? aws_cloudformation_stack.client[each.key].id : each.value.key.id,
  ]
}

# AWS takes a key in one plan of a stage at a time, so a client that changes plans leaves one before it enters the
# other. The resource of the provider would keep the key in the state (hashicorp/terraform-provider-aws#26739).
resource "aws_cloudcontrolapi_resource" "client" {
  for_each = local.clients

  type_name = "AWS::ApiGateway::UsagePlanKey"
  schema    = local.usage_plan_key_schema
  desired_state = jsonencode({
    KeyId       = each.value.key == null ? aws_cloudformation_stack.client[each.key].outputs["KeyId"] : each.value.key.id
    KeyType     = "API_KEY"
    UsagePlanId = aws_api_gateway_usage_plan.this[each.value.plan].id
  })

  # AWS updates no link, and the ID of a key is not known while its stack changes, as to suspend a client. So a link
  # keeps what it has, and is only replaced, when its plan or its key is another.
  lifecycle {
    ignore_changes       = [desired_state]
    replace_triggered_by = [terraform_data.client_plan[each.key]]
  }
}
