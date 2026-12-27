"""What the module does to an API that already exists, planned with the real provider by check:plans.

The alias and the logs cases guard defects of the provider: it replaces a permission given the ARN of
an alias in every apply, and it cannot turn the access logs of a stage off. When one of them turns red
after a new version of the provider, see whether the module still needs its way around it.
"""

import json

ACCOUNT = "123456789012"
REGION = "ca-central-1"
API_ID = "a1b2c3d4e5"
API_ARN = f"arn:aws:apigateway:{REGION}::/apis/{API_ID}"
EXECUTION_ARN = f"arn:aws:execute-api:{REGION}:{ACCOUNT}:{API_ID}"
ENDPOINT = f"https://{API_ID}.execute-api.{REGION}.amazonaws.com"
FUNCTION = f"arn:aws:lambda:{REGION}:{ACCOUNT}:function:orders"
LOG_GROUP_ARN = f"arn:aws:logs:{REGION}:{ACCOUNT}:log-group:/aws/apigateway/CASE"

STAGE = "aws_apigatewayv2_stage.this"
LOG_GROUP = "aws_cloudwatch_log_group.this[0]"
LOGS_SWITCH = "terraform_data.access_logs"

# As jsonencode() writes it: keys in order, and no space.
FORMAT = json.dumps(
    {
        "authorizerError": "$context.authorizer.error",
        "httpMethod": "$context.httpMethod",
        "integrationErrorMessage": "$context.integrationErrorMessage",
        "integrationLatency": "$context.integrationLatency",
        "requestId": "$context.requestId",
        "requestTime": "$context.requestTime",
        "responseLatency": "$context.responseLatency",
        "responseLength": "$context.responseLength",
        "routeKey": "$context.routeKey",
        "sourceIp": "$context.identity.sourceIp",
        "status": "$context.status",
    },
    separators=(",", ":"),
)


def permission(integration, qualifier):
    """What the provider reads back: the function without its qualifier, and the qualifier apart."""
    statement = f"CASE-{API_ID}-integration-{integration}"
    return {
        "id": statement,
        "statement_id": statement,
        "statement_id_prefix": "",
        "action": "lambda:InvokeFunction",
        "function_name": FUNCTION,
        "qualifier": qualifier,
        "principal": "apigateway.amazonaws.com",
        "source_arn": f"{EXECUTION_ARN}/*/*",
        "source_account": "",
        "event_source_token": "",
        "function_url_auth_type": "",
        "invoked_via_function_url": False,
        "principal_org_id": "",
        "region": REGION,
    }


def integration(identifier, function):
    return {
        "id": identifier,
        "api_id": API_ID,
        "integration_type": "AWS_PROXY",
        "integration_subtype": "",
        "integration_method": "POST",
        "integration_uri": function,
        "integration_response_selection_expression": "",
        "payload_format_version": "2.0",
        "timeout_milliseconds": 30000,
        "connection_type": "INTERNET",
        "connection_id": "",
        "content_handling_strategy": "",
        "credentials_arn": "",
        "description": "",
        "passthrough_behavior": "",
        "request_parameters": {},
        "request_templates": {},
        "response_parameters": [],
        "template_selection_expression": "",
        "tls_config": [],
        "region": REGION,
    }


def route(identifier, key, target):
    return {
        "id": identifier,
        "api_id": API_ID,
        "route_key": key,
        "target": f"integrations/{target}",
        "authorization_type": "AWS_IAM",
        "authorization_scopes": [],
        "authorizer_id": "",
        "api_key_required": False,
        "model_selection_expression": "",
        "operation_name": "",
        "request_models": {},
        "request_parameter": [],
        "route_response_selection_expression": "",
        "region": REGION,
    }


def limits(rate, burst):
    return {
        "data_trace_enabled": False,
        "detailed_metrics_enabled": False,
        "logging_level": "",
        "throttling_rate_limit": rate,
        "throttling_burst_limit": burst,
    }


def stored(value, kind):
    typed = {"value": value, "type": kind}
    return {"id": "x", "input": typed, "output": typed, "triggers_replace": None}


def api(logs=True, qualifier=""):
    """The state of the API of call(), with the logs on or off, to the function or to one of its aliases."""
    function = f"{FUNCTION}:{qualifier}" if qualifier else FUNCTION
    state = {
        "aws_apigatewayv2_api.this": {
            "id": API_ID,
            "name": "CASE",
            "arn": API_ARN,
            "execution_arn": EXECUTION_ARN,
            "api_endpoint": ENDPOINT,
            "api_key_selection_expression": "$request.header.x-api-key",
            "route_selection_expression": "$request.method $request.path",
            "protocol_type": "HTTP",
            "ip_address_type": "ipv4",
            "disable_execute_api_endpoint": False,
            "description": "",
            "version": "",
            "cors_configuration": [],
            "region": REGION,
            "tags": {},
            "tags_all": {},
        },
        'aws_lambda_permission.integration["orders"]': permission("orders", qualifier),
        'aws_apigatewayv2_integration.this["GET /orders"]': integration("int1", function),
        'aws_apigatewayv2_integration.this["POST /orders"]': integration("int2", function),
        'aws_apigatewayv2_route.this["GET /orders"]': route("rt1", "GET /orders", "int1"),
        'aws_apigatewayv2_route.this["POST /orders"]': route("rt2", "POST /orders", "int2"),
        LOGS_SWITCH: stored(logs, "bool"),
        STAGE: {
            "id": "$default",
            "name": "$default",
            "api_id": API_ID,
            "arn": f"{API_ARN}/stages/$default",
            "execution_arn": f"{EXECUTION_ARN}/$default",
            "invoke_url": f"{ENDPOINT}/",
            "auto_deploy": True,
            "deployment_id": "d1",
            "client_certificate_id": "",
            "description": "",
            "stage_variables": {},
            "access_log_settings": [{"destination_arn": LOG_GROUP_ARN, "format": FORMAT}] if logs else [],
            "default_route_settings": [limits(1000, 500)],
            "route_settings": [{"route_key": "GET /orders", **limits(5, 10)}],
            "region": REGION,
            "tags": {},
            "tags_all": {},
        },
    }
    if logs:
        state[LOG_GROUP] = {
            "id": "/aws/apigateway/CASE",
            "name": "/aws/apigateway/CASE",
            "name_prefix": "",
            "arn": LOG_GROUP_ARN,
            "retention_in_days": 30,
            "kms_key_id": "",
            "log_group_class": "STANDARD",
            "deletion_protection_enabled": False,
            "skip_destroy": False,
            "region": REGION,
            "tags": {},
            "tags_all": {},
        }
    return state


def call(*lines, destination="orders", function=FUNCTION):
    """Two routes to one function, one of them with a limit of its own."""
    return "\n".join(
        (
            'name = "CASE"',
            f'integrations = {{ {destination} = {{ lambda = {{ arn = "{function}" }} }} }}',
            "routes = {",
            f'"GET /orders" = {{ integration = "{destination}", authorization = "iam", throttling = {{ rate_limit = 5, burst_limit = 10 }} }}',
            f'"POST /orders" = {{ integration = "{destination}", authorization = "iam" }}',
            "}",
            *lines,
        )
    )


CASES = {
    "unchanged": case(call(), api()),
    # https://github.com/hashicorp/terraform-provider-aws/issues/38558
    "alias_unchanged": case(call(function=f"{FUNCTION}:live"), api(qualifier="live")),
    "unchanged_without_logs": case(call("access_logs = { enabled = false }"), api(logs=False)),
    # A shared integration of AWS would have to go before the routes, and AWS would refuse it.
    "integration_renamed": case(
        call(destination="pedidos"),
        api(),
        {
            'aws_lambda_permission.integration["orders"]': "delete",
            'aws_lambda_permission.integration["pedidos"]': "create",
        },
    ),
    # An update would leave the logs on in AWS, and a difference in every plan.
    "logs_turned_off": case(
        call("access_logs = { enabled = false }"), api(), {LOGS_SWITCH: "update", LOG_GROUP: "delete", STAGE: "replace"}
    ),
    "logs_turned_on": case(call(), api(logs=False), {LOGS_SWITCH: "update", LOG_GROUP: "create", STAGE: "replace"}),
}
