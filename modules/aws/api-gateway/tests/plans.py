"""What the module does to an API that already exists, planned with the real provider by check:plans.

The alias and the logs cases guard defects of the provider: it replaces a permission given the ARN of
an alias in every apply, and it cannot turn the access logs of a stage off. When one of them turns red
after a new version of the provider, see whether the module still needs its way around it.

The authorizer cases guard the order of AWS: it deletes no authorizer that a route still asks, and
Terraform would only update such a route after the delete. So the route is replaced, and Terraform
destroys a replaced route before the authorizer it used. The actions are all that this script can check,
and not the order, which `terraform graph -plan` shows.

The service cases guard a defect of the provider: AWS wants every parameter of a service in each update
of its integration, and the provider only sends what changed. So the integration is replaced, and
its route with it, which Terraform destroys first.

The link cases guard the order of AWS with the VPC link: it changes no subnet of a link, and deletes no
link that an integration uses. So a new link comes before the old one goes, and the integration moves to
it in place.

The mapping of a domain is in the logs cases too: AWS deletes no stage that a domain is mapped to, so the
mapping goes before the recreated stage, and comes back after it. The actions are all that this script
checks, and not the order, which `terraform graph -plan` shows.
"""

import json

ACCOUNT = "123456789012"
REGION = "ca-central-1"
API_ID = "a1b2c3d4e5"
API_ARN = f"arn:aws:apigateway:{REGION}::/apis/{API_ID}"
EXECUTION_ARN = f"arn:aws:execute-api:{REGION}:{ACCOUNT}:{API_ID}"
ENDPOINT = f"https://{API_ID}.execute-api.{REGION}.amazonaws.com"
FUNCTION = f"arn:aws:lambda:{REGION}:{ACCOUNT}:function:orders"
LISTENER = f"arn:aws:elasticloadbalancing:{REGION}:{ACCOUNT}:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
AUTHORIZER_FUNCTION = f"arn:aws:lambda:{REGION}:{ACCOUNT}:function:authorizer"
LOG_GROUP_ARN = f"arn:aws:logs:{REGION}:{ACCOUNT}:log-group:/aws/apigateway/CASE"
CERTIFICATE = f"arn:aws:acm:{REGION}:{ACCOUNT}:certificate/11111111-2222-3333-4444-555555555555"
DOMAIN = "shop.example.com"

STAGE = "aws_apigatewayv2_stage.this"
MAPPING = "aws_apigatewayv2_api_mapping.this[0]"
LOG_GROUP = "aws_cloudwatch_log_group.this[0]"
LOGS_SWITCH = "terraform_data.access_logs"

QUEUE_ROLE = f"arn:aws:iam::{ACCOUNT}:role/CASE-jobs"
QUEUE_URL = f"https://sqs.{REGION}.amazonaws.com/{ACCOUNT}/CASE"
# The type of the `service` of an integration, as terraform_data keeps it.
SERVICE_TYPE = ["object", {"parameters": ["map", "string"], "role_arn": "string", "subtype": "string"}]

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


def permission(statement, qualifier, function=FUNCTION, source="/*/*"):
    """What the provider reads back: the function without its qualifier, and the qualifier apart."""
    statement = f"CASE-{API_ID}-{statement}"
    return {
        "id": statement,
        "statement_id": statement,
        "statement_id_prefix": "",
        "action": "lambda:InvokeFunction",
        "function_name": function,
        "qualifier": qualifier,
        "principal": "apigateway.amazonaws.com",
        "source_arn": f"{EXECUTION_ARN}{source}",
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


def action(identifier, role, parameters):
    """An integration of an action of a service, as the provider reads it back."""
    return integration(identifier, "") | {
        "integration_subtype": "SQS-SendMessage",
        "integration_method": "",
        "payload_format_version": "1.0",
        "credentials_arn": role,
        "request_parameters": parameters,
    }


def queue_service(role=QUEUE_ROLE, body="$request.body"):
    """The `service` of the integration of queue_call()."""
    return {"subtype": "SQS-SendMessage", "role_arn": role, "parameters": {"MessageBody": body, "QueueUrl": QUEUE_URL}}


# What a route asks of whoever calls it: iam, or one of the authorizers below.
TYPES = {"iam": ("AWS_IAM", ""), "login": ("JWT", "au-login"), "company": ("CUSTOM", "au-company")}

# The authorizers, as call() declares them.
LOGIN = 'login = { jwt = { issuer = "https://login.example.com", audience = ["shop"] } }'
COMPANY = f'company = {{ lambda = {{ arn = "{AUTHORIZER_FUNCTION}:live", cache_ttl_in_seconds = 60 }} }}'


def authorizer(key, **attributes):
    """An authorizer as the provider reads it back, with what its kind does not have left empty."""
    return {
        "id": TYPES[key][1],
        "api_id": API_ID,
        "name": f"CASE-{key}",
        "authorizer_credentials_arn": "",
        "authorizer_payload_format_version": "",
        "authorizer_result_ttl_in_seconds": 0,
        "authorizer_uri": "",
        "enable_simple_responses": False,
        "jwt_configuration": [],
        "region": REGION,
        **attributes,
    }


AUTHORIZERS = {
    "login": authorizer(
        "login",
        authorizer_type="JWT",
        identity_sources=["$request.header.Authorization"],
        jwt_configuration=[{"audience": ["shop"], "issuer": "https://login.example.com"}],
    ),
    "company": authorizer(
        "company",
        authorizer_type="REQUEST",
        authorizer_payload_format_version="2.0",
        authorizer_result_ttl_in_seconds=60,
        authorizer_uri=f"arn:aws:apigateway:{REGION}:lambda:path/2015-03-31/functions/{AUTHORIZER_FUNCTION}:live/invocations",
        enable_simple_responses=True,
        identity_sources=["$context.routeKey", "$request.header.Authorization"],
    ),
}


def route(identifier, key, target, authorization="iam"):
    return {
        "id": identifier,
        "api_id": API_ID,
        "route_key": key,
        "target": f"integrations/{target}",
        "authorization_type": TYPES[authorization][0],
        "authorization_scopes": [],
        "authorizer_id": TYPES[authorization][1],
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


def asks(authorization):
    """What the module keeps of the authorization of a route, to replace the route when it changes."""
    value = {"authorization": authorization, "type": TYPES[authorization][0]}
    return stored(value, ["object", {"authorization": "string", "type": "string"}])


def routed(key, integration_state, route_state, authorization="iam", service=None):
    """One route, its integration and what the module keeps of them."""
    return {
        f'aws_apigatewayv2_integration.this["{key}"]': integration_state,
        f'aws_apigatewayv2_route.this["{key}"]': route_state,
        f'terraform_data.route_authorization["{key}"]': asks(authorization),
        f'terraform_data.service_action["{key}"]': stored(service, SERVICE_TYPE),
    }


def base(logs=True, route_settings=()):
    """The state of an API, its stage and its logs, without routes."""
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
            "route_settings": list(route_settings),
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


def domain(path):
    """The state of a domain that the module creates, and of the mapping of the API at its path."""
    return {
        "aws_apigatewayv2_domain_name.this[0]": {
            "id": DOMAIN,
            "domain_name": DOMAIN,
            "arn": f"arn:aws:apigateway:{REGION}::/domainnames/{DOMAIN}",
            "api_mapping_selection_expression": "$request.basepath",
            "domain_name_configuration": [
                {
                    "certificate_arn": CERTIFICATE,
                    "endpoint_type": "REGIONAL",
                    "hosted_zone_id": "Z19DQILCV0OWEC",
                    "ip_address_type": "ipv4",
                    "ownership_verification_certificate_arn": "",
                    "security_policy": "TLS_1_2",
                    "target_domain_name": f"d-a1b2c3d4e5.execute-api.{REGION}.amazonaws.com",
                }
            ],
            "mutual_tls_authentication": [],
            "routing_mode": "API_MAPPING_ONLY",
            "timeouts": None,
            "region": REGION,
            "tags": {},
            "tags_all": {},
        },
        MAPPING: {
            "id": "m1a2b3",
            "api_id": API_ID,
            "domain_name": DOMAIN,
            "stage": "$default",
            "api_mapping_key": path,
            "region": REGION,
        },
    }


# The `domain` of call(), at the same path as api(path="shop").
AT_DOMAIN = f'domain = {{ name = "{DOMAIN}", path = "shop", certificate = {{ arn = "{CERTIFICATE}" }} }}'


def api(logs=True, qualifier="", get="iam", post="iam", path=None):
    """The state of the API of call(), with the logs on or off, to the function or to one of its aliases.

    get and post are what each of the two routes asks, with the authorizers that they need. With path, the
    API answers at that path of a domain of its own, and nowhere else.
    """
    function = f"{FUNCTION}:{qualifier}" if qualifier else FUNCTION
    state = base(logs, [{"route_key": "GET /orders", **limits(5, 10)}])
    state['aws_lambda_permission.integration["orders"]'] = permission("integration-orders", qualifier)
    state |= routed("GET /orders", integration("int1", function), route("rt1", "GET /orders", "int1", get), get)
    state |= routed("POST /orders", integration("int2", function), route("rt2", "POST /orders", "int2", post), post)
    for key in sorted({get, post} - {"iam"}):
        state[f'aws_apigatewayv2_authorizer.this["{key}"]'] = AUTHORIZERS[key]
    if "company" in (get, post):
        state['aws_lambda_permission.authorizer["company"]'] = permission(
            "authorizer-company", "live", AUTHORIZER_FUNCTION, "/authorizers/au-company"
        )
    if path is not None:
        state |= domain(path)
        state["aws_apigatewayv2_api.this"]["disable_execute_api_endpoint"] = True
    return state


def queue_api():
    """The state of the API of queue_call()."""
    service = queue_service()
    return base() | routed(
        "POST /jobs",
        action("int3", service["role_arn"], service["parameters"]),
        route("rt3", "POST /jobs", "int3"),
        service=service,
    )


def queue_call(role=QUEUE_ROLE, body="$request.body"):
    """One route that sends the body of the request to a queue, with no function."""
    parameters = f'{{ QueueUrl = "{QUEUE_URL}", MessageBody = "{body}" }}'
    return "\n".join(
        (
            'name = "CASE"',
            f'integrations = {{ jobs = {{ service = {{ subtype = "SQS-SendMessage", role_arn = "{role}", parameters = {parameters} }} }} }}',
            'routes = { "POST /jobs" = { integration = "jobs", authorization = "iam" } }',
        )
    )


def rule(identifier, group, referenced, description):
    """A rule of a security group, on port 443, as the provider reads it back."""
    return {
        "id": identifier,
        "security_group_rule_id": identifier,
        "arn": f"arn:aws:ec2:{REGION}:{ACCOUNT}:security-group-rule/{identifier}",
        "security_group_id": group,
        "referenced_security_group_id": referenced,
        "description": description,
        "ip_protocol": "tcp",
        "from_port": 443,
        "to_port": 443,
        "cidr_ipv4": None,
        "cidr_ipv6": None,
        "prefix_list_id": None,
        "region": REGION,
        "tags": None,
        "tags_all": {},
    }


def link_api():
    """The state of the API of link_call(): its link, the rules and the integration behind the load balancer."""
    private = {
        "integration_type": "HTTP_PROXY",
        "integration_method": "ANY",
        "integration_uri": LISTENER,
        "connection_type": "VPC_LINK",
        "connection_id": "vl-1",
        "payload_format_version": "1.0",
        "request_parameters": {"overwrite:header.Host": "orders.example.com"},
        "tls_config": [{"server_name_to_verify": "orders.example.com"}],
    }
    state = base() | routed("ANY /app/{proxy+}", integration("int9", "") | private, route("rt9", "ANY /app/{proxy+}", "int9"))
    state["aws_security_group.vpc_link[0]"] = {
        "schema_version": 1,
        "id": "sg-link",
        "arn": f"arn:aws:ec2:{REGION}:{ACCOUNT}:security-group/sg-link",
        "name": "CASE-vpc-link",
        "name_prefix": "",
        "description": "VPC link of the API Gateway of the same name",
        "vpc_id": "vpc-0123456789abcdef0",
        "owner_id": ACCOUNT,
        "ingress": [],
        "egress": [],
        "revoke_rules_on_delete": False,
        "timeouts": None,
        "region": REGION,
        "tags": {},
        "tags_all": {},
    }
    state["aws_apigatewayv2_vpc_link.this[0]"] = {
        "id": "vl-1",
        "name": "CASE",
        "arn": f"arn:aws:apigateway:{REGION}::/vpclinks/vl-1",
        "security_group_ids": ["sg-link"],
        "subnet_ids": ["subnet-a", "subnet-b"],
        "region": REGION,
        "tags": {},
        "tags_all": {},
    }
    state['aws_vpc_security_group_egress_rule.vpc_link["app"]'] = rule("sgr-1", "sg-link", "sg-0alb", "To the load balancer of app")
    state['aws_vpc_security_group_ingress_rule.load_balancer["app"]'] = rule("sgr-2", "sg-0alb", "sg-link", "From the VPC link of CASE")
    return state


def link_call(subnets='["subnet-a", "subnet-b"]'):
    """One route to a load balancer on HTTPS, through a link that the module creates."""
    destination = (
        f'{{ listener_arn = "{LISTENER}", server_name = "orders.example.com", security_group = {{ id = "sg-0alb" }} }}'
    )
    return "\n".join(
        (
            'name = "CASE"',
            f'vpc_link = {{ vpc_id = "vpc-0123456789abcdef0", subnet_ids = {subnets} }}',
            f"integrations = {{ app = {{ load_balancer = {destination} }} }}",
            'routes = { "ANY /app/{proxy+}" = { integration = "app", authorization = "iam" } }',
        )
    )


def call(*lines, destination="orders", function=FUNCTION, get="iam", post="iam", site=False):
    """Two routes to one function, one of them with a limit of its own.

    With site, GET /orders goes to a public URL instead.
    """
    integrations = f'{destination} = {{ lambda = {{ arn = "{function}" }} }}'
    if site:
        integrations += ', site = { http = { url = "https://example.com" } }'
    read = "site" if site else destination
    return "\n".join(
        (
            'name = "CASE"',
            f"integrations = {{ {integrations} }}",
            "routes = {",
            f'"GET /orders" = {{ integration = "{read}", authorization = "{get}", throttling = {{ rate_limit = 5, burst_limit = 10 }} }}',
            f'"POST /orders" = {{ integration = "{destination}", authorization = "{post}" }}',
            "}",
            *lines,
        )
    )


def call_from_contract(get, post):
    """The same routes as call(), read from the operations of a document."""
    operations = f'get = {{ security = [{{ {get} = [] }}] }}, post = {{ security = [{{ {post} = [] }}] }}'
    return "\n".join(
        (
            'name = "CASE"',
            f'integrations = {{ orders = {{ lambda = {{ arn = "{FUNCTION}" }} }} }}',
            f"authorizers = {{ {LOGIN}, {COMPANY} }}",
            "contract = {",
            f'openapi = jsonencode({{ openapi = "3.1.0", paths = {{ "/orders" = {{ {operations} }} }} }})',
            'integration = "orders"',
            'operations = { "GET /orders" = { throttling = { rate_limit = 5, burst_limit = 10 } } }',
            "}",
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
    "unchanged_domain": case(call(AT_DOMAIN), api(path="shop")),
    # An update would leave the logs on in AWS, and a difference in every plan.
    "logs_turned_off": case(
        call("access_logs = { enabled = false }", AT_DOMAIN),
        api(path="shop"),
        {LOGS_SWITCH: "update", LOG_GROUP: "delete", STAGE: "replace", MAPPING: "replace"},
    ),
    "logs_turned_on": case(
        call(AT_DOMAIN),
        api(logs=False, path="shop"),
        {LOGS_SWITCH: "update", LOG_GROUP: "create", STAGE: "replace", MAPPING: "replace"},
    ),
    # https://github.com/hashicorp/terraform-provider-aws/issues/38558
    "authorizers_unchanged": case(
        call(f"authorizers = {{ {LOGIN}, {COMPANY} }}", get="login", post="company"), api(get="login", post="company")
    ),
    # A caller that moves from routes to a contract, or back, changes nothing in AWS.
    "routes_moved_to_a_contract": case(call_from_contract("login", "company"), api(get="login", post="company")),
    # AWS refuses to delete an authorizer that a route still asks, so the route must go before it.
    "authorizer_left_by_its_route": case(
        call(get="iam"),
        api(get="login"),
        {
            'aws_apigatewayv2_authorizer.this["login"]': "delete",
            'aws_apigatewayv2_route.this["GET /orders"]': "replace",
            'terraform_data.route_authorization["GET /orders"]': "update",
        },
    ),
    "unchanged_service": case(queue_call(), queue_api()),
    # AWS refuses an update of the role of a service without every parameter of it.
    # https://github.com/hashicorp/terraform-provider-aws/issues/22647
    "service_role_changed": case(
        queue_call(role=f"{QUEUE_ROLE}-2"),
        queue_api(),
        {
            'terraform_data.service_action["POST /jobs"]': "update",
            'aws_apigatewayv2_integration.this["POST /jobs"]': "replace",
            'aws_apigatewayv2_route.this["POST /jobs"]': "replace",
        },
    ),
    "service_parameter_changed": case(
        queue_call(body="$request.body.order"),
        queue_api(),
        {
            'terraform_data.service_action["POST /jobs"]': "update",
            'aws_apigatewayv2_integration.this["POST /jobs"]': "replace",
            'aws_apigatewayv2_route.this["POST /jobs"]': "replace",
        },
    ),
    # AWS refuses to delete an integration that a route still uses, so the route goes before it.
    "function_replaced_by_a_url": case(
        call(site=True),
        api(),
        {
            'aws_apigatewayv2_integration.this["GET /orders"]': "replace",
            'aws_apigatewayv2_route.this["GET /orders"]': "replace",
        },
    ),
    "unchanged_link": case(link_call(), link_api()),
    "link_subnets_changed": case(
        link_call(subnets='["subnet-a", "subnet-c"]'),
        link_api(),
        {"aws_apigatewayv2_vpc_link.this[0]": "create_then_delete", "aws_apigatewayv2_integration.this[\"ANY /app/{proxy+}\"]": "update"},
    ),
    "authorizer_changes_kind": case(
        call(f'authorizers = {{ login = {{ lambda = {{ arn = "{AUTHORIZER_FUNCTION}" }} }} }}', get="login"),
        api(get="login"),
        {
            'aws_apigatewayv2_authorizer.this["login"]': "update",
            'aws_lambda_permission.authorizer["login"]': "create",
            'aws_apigatewayv2_route.this["GET /orders"]': "replace",
            'terraform_data.route_authorization["GET /orders"]': "update",
        },
    ),
}
