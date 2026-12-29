"""What the module does to an API that already exists, planned with the real provider by check:plans.

The stage is created before it is destroyed, and Terraform passes that on to everything the stage depends
on. So the permission of a new function comes before the stage that names it, and the old permission, the
VPC link, its security group and the log groups only go after the stage has left them. The cases that have
an order prove it in the graph of the apply. The state records what an apply records, the dependencies and
create_before_destroy: without them a case would not tell the orders apart.

The client cases guard two orders of AWS, which takes a key in one plan of a stage at a time and deletes no
key from under its link without complaint from the CI. So a client that changes plans leaves one before it
enters the other, and the link of a client that leaves goes before the stack of its key.

AWS also updates no link, and the provider plans an update whenever an ID that the link takes is not known.
So the link ignores its own desired_state, and is replaced when what terraform_data keeps of it changes.
problems() checks that the new link takes the new plan and the new key, which the actions do not tell. When
one of them turns red after a new version of the provider or of Terraform, see whether the module still
needs its way around it.
"""

import hashlib
import json

ACCOUNT = "123456789012"
REGION = "ca-central-1"
API_ID = "a1b2c3d4e5"
EXECUTION_ARN = f"arn:aws:execute-api:{REGION}:{ACCOUNT}:{API_ID}"
REST_API_ARN = f"arn:aws:apigateway:{REGION}::/restapis/{API_ID}"
FUNCTION = f"arn:aws:lambda:{REGION}:{ACCOUNT}:function:"
LISTENER = f"arn:aws:elasticloadbalancing:{REGION}:{ACCOUNT}:listener/app/main/50dc6c495c0c9188/f2f7dc8efc522ab2"
CERTIFICATE = f"arn:aws:acm:{REGION}:{ACCOUNT}:certificate/11111111-2222-3333-4444-555555555555"
WEB_ACL = f"arn:aws:wafv2:{REGION}:{ACCOUNT}:regional/webacl/main/1"
DOMAIN = "api.example.com"
LOAD_BALANCER_GROUP = "sg-0balancer"
LINK_GROUP = "sg-0link"
SECURITY_POLICY = "SecurityPolicy_TLS13_1_2_PFS_PQ_2025_09"

STAGE = "aws_api_gateway_stage.this"
PUT = "aws_api_gateway_rest_api_put.this"
DEPLOYMENT = "aws_api_gateway_deployment.this"
DEFAULT_SETTINGS = "aws_api_gateway_method_settings.default"
ORDERS_SETTINGS = 'aws_api_gateway_method_settings.route["GET /orders"]'
ACCESS_LOG = "aws_cloudwatch_log_group.access[0]"
EXECUTION_LOG = "aws_cloudwatch_log_group.execution[0]"
MAPPING = "aws_apigatewayv2_api_mapping.this[0]"
DOMAIN_NAME = "aws_api_gateway_domain_name.this[0]"
LINK = "aws_apigatewayv2_vpc_link.this[0]"
GROUP = "aws_security_group.vpc_link[0]"
EGRESS = 'aws_vpc_security_group_egress_rule.vpc_link["site"]'
INGRESS = 'aws_vpc_security_group_ingress_rule.load_balancer["site"]'
ASSOCIATION = "aws_wafv2_web_acl_association.this[0]"


def permission_of(kind, key):
    return f'aws_lambda_permission.{kind}["{key}"]'


def client(name):
    """The three resources of a client with a key that the module creates."""
    return [f'{kind}["{name}"]' for kind in ("aws_cloudformation_stack.client", "terraform_data.client_plan", "aws_cloudcontrolapi_resource.client")]


def stack_of(name):
    return client(name)[0]


def plan_of(name):
    return client(name)[1]


def link_of(name):
    return client(name)[2]


def usage_plan(key):
    return f'aws_api_gateway_usage_plan.this["{key}"]'


def document(value):
    """As jsonencode() writes it: keys in order, and no space."""
    return json.dumps(value, separators=(",", ":"), sort_keys=True)


# The call of every case but for what each one changes. Its name is the same in all of them, so that they
# share one state.
INTEGRATIONS = {
    "orders": {"lambda": {"arn": f"{FUNCTION}orders:live"}},
    "users": {"lambda": {"arn": f"{FUNCTION}users"}},
    "site": {"load_balancer": {"listener_arn": LISTENER, "security_group": {"id": LOAD_BALANCER_GROUP}}},
}
AUTHORIZERS = {"company": {"lambda": {"arn": f"{FUNCTION}company"}}}
ORDERS = {"integration": "orders", "authorization": "company", "throttling": {"rate_limit": 5, "burst_limit": 10}}
USERS = {"integration": "users", "authorization": "iam", "api_key_required": True}
APP = {"integration": "site", "authorization": "public"}
ROUTES = {"GET /orders": ORDERS, "GET /users": USERS, "ANY /app/{proxy+}": APP}
CLIENTS = {"free": {"clients": {"acme": {}, "globex": {}}}, "pro": {"clients": {"contoso": {"key": {"id": "own0001"}}}}}
CALL = {
    "name": "shop",
    "integrations": INTEGRATIONS,
    "authorizers": AUTHORIZERS,
    "routes": ROUTES,
    "vpc_link": {"vpc_id": "vpc-1", "subnet_ids": ["subnet-1", "subnet-2"]},
    "execute_api_endpoint": False,
    "domain": {"name": DOMAIN, "path": "shop", "certificate": {"arn": CERTIFICATE}},
    "usage_plans": CLIENTS,
    "web_acl": {"arn": WEB_ACL},
}


def call(**differences):
    return "\n".join(f"  {key} = {json.dumps(value)}" for key, value in (CALL | differences).items())


def without(values, *keys):
    return {key: value for key, value in values.items() if key not in keys}


def function_route(variable, *security):
    """An operation that a function of this account answers, named by a stage variable."""
    return {
        "parameters": [],
        "responses": {},
        "security": [{scheme: []} for scheme in security],
        "x-amazon-apigateway-integration": {
            "httpMethod": "POST",
            "passthroughBehavior": "when_no_match",
            "timeoutInMillis": 29000,
            "type": "aws_proxy",
            "uri": f"arn:aws:apigateway:{REGION}:lambda:path/2015-03-31/functions/{FUNCTION}${{stageVariables.{variable}}}/invocations",
        },
    }


def header_scheme(name, **extensions):
    return {"type": "apiKey", "in": "header", "name": name, **extensions}


# What the module imports for CALL.
DOCUMENT = {
    "openapi": "3.0.1",
    "info": {"title": "shop", "version": "1.0"},
    "servers": [{"url": "/", "x-amazon-apigateway-endpoint-configuration": {"disableExecuteApiEndpoint": True}}],
    "components": {
        "securitySchemes": {
            "api_key": header_scheme("x-api-key"),
            "company": header_scheme(
                "Authorization",
                **{
                    "x-amazon-apigateway-authorizer": {
                        "authorizerResultTtlInSeconds": 0,
                        "authorizerUri": f"arn:aws:apigateway:{REGION}:lambda:path/2015-03-31/functions/{FUNCTION}company/invocations",
                        "identitySource": "method.request.header.Authorization",
                        "type": "request",
                    },
                    "x-amazon-apigateway-authtype": "custom",
                },
            ),
            "iam": header_scheme("Authorization", **{"x-amazon-apigateway-authtype": "awsSigv4"}),
        }
    },
    "paths": {
        "/app/{proxy+}": {
            "x-amazon-apigateway-any-method": {
                "parameters": [{"in": "path", "name": "proxy", "required": True, "schema": {"type": "string"}}],
                "responses": {},
                "security": [],
                "x-amazon-apigateway-auth": {"type": "NONE"},
                "x-amazon-apigateway-integration": {
                    "connectionId": "${stageVariables.vpc_link_id}",
                    "connectionType": "VPC_LINK",
                    "httpMethod": "ANY",
                    "integrationTarget": LISTENER.replace(":listener/", ":loadbalancer/").rsplit("/", 1)[0],
                    "passthroughBehavior": "when_no_match",
                    "requestParameters": {"integration.request.path.proxy": "method.request.path.proxy"},
                    "timeoutInMillis": 29000,
                    "type": "http_proxy",
                    "uri": "http://shop:443/app/{proxy}",
                },
            }
        },
        "/orders": {"get": function_route("orders", "company")},
        "/users": {"get": function_route("users", "iam", "api_key")},
    },
    "x-amazon-apigateway-api-key-source": "HEADER",
    "x-amazon-apigateway-endpoint-access-mode": "BASIC",
    "x-amazon-apigateway-gateway-responses": {},
    "x-amazon-apigateway-security-policy": SECURITY_POLICY,
}

# As jsonencode() writes it, the format of the access log.
LOG_FORMAT = document(
    {
        "authorizerError": "$context.authorizer.error",
        "httpMethod": "$context.httpMethod",
        "integrationErrorMessage": "$context.integrationErrorMessage",
        "integrationLatency": "$context.integrationLatency",
        "requestId": "$context.requestId",
        "requestTime": "$context.requestTime",
        "responseLatency": "$context.responseLatency",
        "responseLength": "$context.responseLength",
        "routeKey": "$context.httpMethod $context.resourcePath",
        "sourceIp": "$context.identity.sourceIp",
        "status": "$context.status",
        "wafError": "$context.waf.error",
        "wafResponseCode": "$context.wafResponseCode",
    }
)

# The schema of the link of a client, which the module writes so that the plan does not ask AWS for it.
LINK_SCHEMA = document(
    {
        "additionalProperties": False,
        "createOnlyProperties": ["/properties/KeyId", "/properties/KeyType", "/properties/UsagePlanId"],
        "description": "Link of a client to a usage plan",
        "primaryIdentifier": ["/properties/Id"],
        "properties": {name: {"type": "string"} for name in ("Id", "KeyId", "KeyType", "UsagePlanId")},
        "readOnlyProperties": ["/properties/Id"],
        "required": ["KeyId", "KeyType", "UsagePlanId"],
        "typeName": "AWS::ApiGateway::UsagePlanKey",
    }
)

TAGLESS = {"region": REGION, "tags": {}, "tags_all": {}}


def recorded(attributes):
    """A resource that the stage depends on, as an apply of the module records it."""
    return attributes | {"create_before_destroy": True}


def permission(kind, key, function, qualifier="", source="/*/*"):
    """What the provider reads back: the function without its qualifier, and the qualifier apart."""
    statement = f"shop-{API_ID}-{kind}-{key}"
    return recorded(
        {
            "id": statement,
            "statement_id": statement,
            "statement_id_prefix": "",
            "action": "lambda:InvokeFunction",
            "function_name": f"{FUNCTION}{function}",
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
    )


def log_group(name):
    return recorded(
        {
            "id": name,
            "name": name,
            "name_prefix": "",
            "arn": f"arn:aws:logs:{REGION}:{ACCOUNT}:log-group:{name}",
            "retention_in_days": 30,
            "kms_key_id": "",
            "log_group_class": "STANDARD",
            "deletion_protection_enabled": False,
            "skip_destroy": False,
            **TAGLESS,
        }
    )


def method_settings(path, rate, burst):
    return {
        "id": f"{API_ID}-live-{path}",
        "rest_api_id": API_ID,
        "stage_name": "live",
        "method_path": path,
        "settings": [
            {
                "metrics_enabled": False,
                "logging_level": "ERROR",
                "data_trace_enabled": False,
                "throttling_rate_limit": rate,
                "throttling_burst_limit": burst,
                "caching_enabled": False,
                "cache_data_encrypted": False,
                "cache_ttl_in_seconds": 300,
                "require_authorization_for_cache_control": True,
                "unauthorized_cache_control_header_strategy": "SUCCEED_WITH_RESPONSE_HEADER",
            }
        ],
        "region": REGION,
    }


def rule(identifier, group, other, description):
    return recorded(
        {
            "id": identifier,
            "security_group_rule_id": identifier,
            "arn": f"arn:aws:ec2:{REGION}:{ACCOUNT}:security-group-rule/{identifier}",
            "security_group_id": group,
            "referenced_security_group_id": other,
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
    )


def plan_state(key, throttle=(), quota=()):
    return {
        "id": f"up-{key}",
        "arn": f"arn:aws:apigateway:{REGION}::/usageplans/up-{key}",
        "name": f"shop-{key}",
        "description": "",
        "product_code": "",
        "api_stages": [{"api_id": API_ID, "stage": "live", "throttle": []}],
        "throttle_settings": list(throttle),
        "quota_settings": list(quota),
        **TAGLESS,
    }


def stored(plan, key):
    """What the module keeps of the link of a client, to replace the link when one of the two changes."""
    typed = {"value": [plan, key], "type": ["tuple", ["string", "string"]]}
    return {"id": f"{plan}:{key}", "input": typed, "output": typed, "triggers_replace": None}


def key_link(plan, key):
    desired = document({"KeyId": key, "KeyType": "API_KEY", "UsagePlanId": f"up-{plan}"})
    return {
        "id": f"up-{plan}:{key}",
        "type_name": "AWS::ApiGateway::UsagePlanKey",
        "schema": LINK_SCHEMA,
        "desired_state": desired,
        "properties": desired,
        "role_arn": None,
        "type_version_id": None,
        "region": REGION,
        "timeouts": None,
        "sensitive_attributes": ["schema"],
    }


def own_client(name, plan, enabled=True):
    """A client with a key that the module creates: its stack, its plan and its link."""
    template = {
        "Resources": {"Key": {"Type": "AWS::ApiGateway::ApiKey", "Properties": {"Name": f"shop-{name}", "Enabled": enabled}}},
        "Outputs": {"KeyId": {"Value": {"Ref": "Key"}}},
    }
    stack = f"arn:aws:cloudformation:{REGION}:{ACCOUNT}:stack/shop-client-{name}/1"
    return {
        stack_of(name): {
            "id": stack,
            "name": f"shop-client-{name}",
            "template_body": document(template),
            "outputs": {"KeyId": f"key-{name}"},
            "parameters": {},
            "capabilities": None,
            "disable_rollback": False,
            "iam_role_arn": "",
            "notification_arns": None,
            "on_failure": None,
            "policy_body": None,
            "policy_url": None,
            "template_url": None,
            "timeout_in_minutes": None,
            "timeouts": None,
            **TAGLESS,
        },
        plan_of(name): stored(f"up-{plan}", stack),
        link_of(name): key_link(plan, f"key-{name}"),
    }


def applied():
    """The state of an apply of CALL."""
    access, execution = "/aws/apigateway/shop", f"API-Gateway-Execution-Logs_{API_ID}/live"
    return {
        "aws_api_gateway_rest_api.this": recorded(
            {
                "id": API_ID,
                "arn": REST_API_ARN,
                "execution_arn": EXECUTION_ARN,
                "name": "shop",
                "description": "",
                "api_key_source": "HEADER",
                "disable_execute_api_endpoint": True,
                "endpoint_access_mode": "BASIC",
                "endpoint_configuration": [{"ip_address_type": "ipv4", "types": ["REGIONAL"], "vpc_endpoint_ids": []}],
                "security_policy": SECURITY_POLICY,
                "binary_media_types": [],
                "minimum_compression_size": "",
                "policy": "",
                "root_resource_id": "root",
                "created_date": "2026-01-01T00:00:00Z",
                "timeouts": {"create": "20m", "delete": None, "update": "20m"},
                **TAGLESS,
            }
        ),
        PUT: recorded({"rest_api_id": API_ID, "body": document(DOCUMENT), "fail_on_warnings": True, "region": REGION}),
        DEPLOYMENT: recorded(
            {
                "id": "dep1",
                "rest_api_id": API_ID,
                "description": "",
                "triggers": {"document": hashlib.sha1(document(DOCUMENT).encode()).hexdigest()},
                "created_date": "2026-01-01T00:00:00Z",
                "region": REGION,
            }
        ),
        STAGE: recorded(
            {
                "id": f"ags-{API_ID}-live",
                "rest_api_id": API_ID,
                "stage_name": "live",
                "deployment_id": "dep1",
                "arn": f"{REST_API_ARN}/stages/live",
                "execution_arn": f"{EXECUTION_ARN}/live",
                "invoke_url": f"https://{API_ID}.execute-api.{REGION}.amazonaws.com/live",
                "variables": {"orders": "orders:live", "users": "users", "vpc_link_id": "vl1"},
                "access_log_settings": [{"destination_arn": f"arn:aws:logs:{REGION}:{ACCOUNT}:log-group:{access}", "format": LOG_FORMAT}],
                "cache_cluster_enabled": False,
                "xray_tracing_enabled": False,
                "canary_settings": [],
                "client_certificate_id": "",
                "description": "",
                "documentation_version": "",
                "web_acl_arn": WEB_ACL,
                **TAGLESS,
            }
        ),
        DEFAULT_SETTINGS: method_settings("*/*", 1000, 500),
        ORDERS_SETTINGS: method_settings("~1orders/GET", 5, 10),
        ASSOCIATION: {"id": f"{WEB_ACL},{REST_API_ARN}/stages/live", "resource_arn": f"{REST_API_ARN}/stages/live", "web_acl_arn": WEB_ACL, "region": REGION},
        ACCESS_LOG: log_group(access),
        EXECUTION_LOG: log_group(execution),
        permission_of("integration", "orders"): permission("integration", "orders", "orders", "live"),
        permission_of("integration", "users"): permission("integration", "users", "users"),
        permission_of("authorizer", "company"): permission("authorizer", "company", "company", source="/authorizers/*"),
        LINK: recorded(
            {
                "id": "vl1",
                "arn": f"arn:aws:apigateway:{REGION}::/vpclinks/vl1",
                "name": "shop",
                "security_group_ids": [LINK_GROUP],
                "subnet_ids": ["subnet-1", "subnet-2"],
                **TAGLESS,
            }
        ),
        GROUP: recorded(
            {
                "schema_version": 1,
                "id": LINK_GROUP,
                "arn": f"arn:aws:ec2:{REGION}:{ACCOUNT}:security-group/{LINK_GROUP}",
                "name": "shop-vpc-link",
                "name_prefix": "",
                "description": "VPC link of the API Gateway of the same name",
                "vpc_id": "vpc-1",
                "owner_id": ACCOUNT,
                "revoke_rules_on_delete": False,
                "egress": [],
                "ingress": [],
                "timeouts": None,
                **TAGLESS,
            }
        ),
        EGRESS: rule("sgr-egress", LINK_GROUP, LOAD_BALANCER_GROUP, "To the load balancer of site"),
        INGRESS: rule("sgr-ingress", LOAD_BALANCER_GROUP, LINK_GROUP, "From the VPC link of shop"),
        DOMAIN_NAME: {
            "id": DOMAIN,
            "domain_name": DOMAIN,
            "domain_name_id": "",
            "arn": f"arn:aws:apigateway:{REGION}::/domainnames/{DOMAIN}",
            "regional_certificate_arn": CERTIFICATE,
            "regional_certificate_name": "",
            "regional_domain_name": f"d-a1b2c3d4e5.execute-api.{REGION}.amazonaws.com",
            "regional_zone_id": "Z19DQILCV0OWEC",
            "certificate_arn": "",
            "certificate_body": "",
            "certificate_chain": "",
            "certificate_name": "",
            "certificate_private_key": "",
            "certificate_upload_date": "",
            "cloudfront_domain_name": "",
            "cloudfront_zone_id": "",
            "endpoint_access_mode": "",
            "endpoint_configuration": [{"ip_address_type": "ipv4", "types": ["REGIONAL"]}],
            "mutual_tls_authentication": [],
            "ownership_verification_certificate_arn": "",
            "policy": "",
            "routing_mode": "BASE_PATH_MAPPING_ONLY",
            "security_policy": "TLS_1_2",
            "sensitive_attributes": ["certificate_private_key"],
            **TAGLESS,
        },
        MAPPING: {"id": "m1a2b3", "api_id": API_ID, "domain_name": DOMAIN, "stage": "live", "api_mapping_key": "shop", "region": REGION},
        usage_plan("free"): plan_state("free"),
        usage_plan("pro"): plan_state("pro"),
        **own_client("acme", "free"),
        **own_client("globex", "free"),
        plan_of("contoso"): stored("up-pro", "own0001"),
        link_of("contoso"): key_link("pro", "own0001"),
    }


# The import and the publication of another document: the new one is published before the old one goes.
PUBLISHED = {PUT: "create_then_delete", DEPLOYMENT: "create_then_delete", STAGE: "update"}


def permission_first(kind, new, old=None):
    """The permission of a function comes before the stage, and the one that it replaces only goes after."""
    return [(permission_of(kind, new), STAGE), (STAGE, f"{permission_of(kind, old or new)} (destroy)")]


def with_stage_first(*destroyed):
    """What the stage used only goes after the stage has left it."""
    return [(STAGE, f"{address} (destroy)") for address in destroyed]


# What a client has more in a plan with limits of its own, and what a suspended key looks like.
LIMITED = {"free": CLIENTS["free"] | {"throttling": {"rate_limit": 10, "burst_limit": 5}, "quota": {"limit": 1000, "period": "MONTH"}}, "pro": CLIENTS["pro"]}
LIMITED["free"] = LIMITED["free"] | {"clients": {"acme": {}, "globex": {"enabled": False}}}


def limited():
    return applied() | {
        usage_plan("free"): plan_state("free", [{"rate_limit": 10, "burst_limit": 5}], [{"limit": 1000, "offset": 0, "period": "MONTH"}]),
        **own_client("globex", "free", enabled=False),
    }


def clients(**free_and_pro):
    return call(usage_plans=CLIENTS | free_and_pro)


def leaves_first(name):
    """The old link goes before the new plan or key is recorded: an apply that stops in between tries again."""
    return [(f"{link_of(name)} (destroy)", plan_of(name))]


def problems(planned):
    """A link must take the usage plan and the key of its client. One that is replaced and kept its old desired_state,
    as ignore_changes does to one that changes in place, has the same actions."""
    wrong = []
    for address, link in planned.items():
        if not address.startswith("aws_cloudcontrolapi_resource.client["):
            continue
        name = address[address.index("[") + 2 : -2]
        # What an attribute only known at the apply leaves: nothing, or None in a list.
        plan, own_key = planned[plan_of(name)].get("input") or (None, None)
        stack = planned.get(stack_of(name))
        new_key = own_key is None if stack is None else "id" not in stack
        desired = link.get("desired_state")
        if plan is None or new_key:
            if desired is not None:
                wrong.append(f"{address} keeps {desired}, and its plan or its key is only known at the apply")
            continue
        # The ID of a key is not known while its stack changes.
        key = own_key if stack is None else stack.get("outputs", {}).get("KeyId")
        taken = json.loads(desired or "{}")
        if taken.get("UsagePlanId") != plan or key not in (None, taken.get("KeyId")):
            wrong.append(f"{address} takes {desired}, and its client is of the plan {plan} with the key {key}")
    return wrong


CASES = {
    "nothing": case(call(), applied()),
    "new_route": case(
        call(routes=ROUTES | {"GET /users/{id}": {"integration": "users", "authorization": "iam"}}),
        applied(),
        PUBLISHED,
    ),
    "route_with_a_limit_leaves": case(
        call(routes=without(ROUTES, "GET /orders")),
        applied(),
        PUBLISHED | {ORDERS_SETTINGS: "delete"},
    ),
    "function_of_another_name": case(
        call(integrations=INTEGRATIONS | {"users": {"lambda": {"arn": f"{FUNCTION}people"}}}),
        applied(),
        {permission_of("integration", "users"): "create_then_delete", STAGE: "update"},
        order=permission_first("integration", "users"),
    ),
    "authorizer_of_another_function": case(
        call(authorizers={"company": {"lambda": {"arn": f"{FUNCTION}staff"}}}),
        applied(),
        PUBLISHED | {permission_of("authorizer", "company"): "create_then_delete"},
        order=permission_first("authorizer", "company"),
    ),
    # A route still has to ask a key, so that the usage plans stay.
    "integration_leaves": case(
        call(integrations=without(INTEGRATIONS, "users"), routes={"GET /orders": ORDERS | {"api_key_required": True}, "ANY /app/{proxy+}": APP}),
        applied(),
        PUBLISHED | {permission_of("integration", "users"): "delete"},
        order=with_stage_first(permission_of("integration", "users")),
    ),
    "integration_renamed": case(
        call(
            integrations=without(INTEGRATIONS, "users") | {"people": INTEGRATIONS["users"]},
            routes=ROUTES | {"GET /users": USERS | {"integration": "people"}},
        ),
        applied(),
        PUBLISHED | {permission_of("integration", "users"): "delete", permission_of("integration", "people"): "create"},
        order=permission_first("integration", "people", "users"),
    ),
    "link_leaves": case(
        call(integrations=without(INTEGRATIONS, "site"), routes=without(ROUTES, "ANY /app/{proxy+}"), vpc_link=None),
        applied(),
        PUBLISHED | {LINK: "delete", GROUP: "delete", EGRESS: "delete", INGRESS: "delete"},
        order=with_stage_first(LINK) + [(f"{LINK} (destroy)", f"{GROUP} (destroy)")],
    ),
    "link_changes_subnets": case(
        call(vpc_link={"vpc_id": "vpc-1", "subnet_ids": ["subnet-3", "subnet-4"]}),
        applied(),
        {LINK: "create_then_delete", STAGE: "update"},
        order=[(LINK, STAGE), *with_stage_first(LINK)],
    ),
    "logs_off": case(
        call(access_logs={"enabled": False}, execution_logs={"level": "OFF"}),
        applied(),
        {ACCESS_LOG: "delete", EXECUTION_LOG: "delete", STAGE: "update", DEFAULT_SETTINGS: "update", ORDERS_SETTINGS: "update"},
        order=with_stage_first(ACCESS_LOG, EXECUTION_LOG),
    ),
    # AWS deletes no stage that a domain or a usage plan points to: both move to the new one first, and the old one
    # keeps the limit of the stage until then. Its web ACL comes off before: see the header of the module.
    "stage_renamed": case(
        call(stage_name="v1"),
        applied(),
        {
            STAGE: "create_then_delete",
            EXECUTION_LOG: "create_then_delete",
            DEFAULT_SETTINGS: "create_then_delete",
            ORDERS_SETTINGS: "delete_then_create",
            MAPPING: "update",
            ASSOCIATION: "delete_then_create",
            usage_plan("free"): "update",
            usage_plan("pro"): "update",
        },
        order=[
            (STAGE, MAPPING),
            (MAPPING, f"{STAGE} (destroy)"),
            (MAPPING, f"{DEFAULT_SETTINGS} (destroy)"),
            (usage_plan("free"), f"{STAGE} (destroy)"),
            (usage_plan("pro"), f"{STAGE} (destroy)"),
        ],
    ),
    "domain_leaves": case(call(domain=None), applied(), {MAPPING: "delete", DOMAIN_NAME: "delete"}),
    # Never create_before_destroy: the deletion of an association only names the stage, and would take the new one.
    "another_web_acl": case(
        call(web_acl={"arn": WEB_ACL.replace("main/1", "other/2")}),
        applied(),
        {ASSOCIATION: "delete_then_create"},
    ),
    "clients_unchanged": case(clients(**LIMITED), limited()),
    "new_client": case(
        clients(free={"clients": CLIENTS["free"]["clients"] | {"initech": {}}}),
        applied(),
        {address: "create" for address in client("initech")},
    ),
    "client_moves_to_a_plan": case(
        clients(free={"clients": {"globex": {}}}, pro={"clients": CLIENTS["pro"]["clients"] | {"acme": {}}}),
        applied(),
        {plan_of("acme"): "update", link_of("acme"): "delete_then_create"},
        order=leaves_first("acme"),
    ),
    "client_moves_to_a_new_plan": case(
        clients(free={"clients": {"globex": {}}}, gold={"clients": {"acme": {}}}),
        applied(),
        {usage_plan("gold"): "create", plan_of("acme"): "update", link_of("acme"): "delete_then_create"},
        order=leaves_first("acme"),
    ),
    "client_takes_another_key": case(
        clients(pro={"clients": {"contoso": {"key": {"id": "own0002"}}}}),
        applied(),
        {plan_of("contoso"): "update", link_of("contoso"): "delete_then_create"},
        order=leaves_first("contoso"),
    ),
    "client_leaves": case(
        clients(free={"clients": {"acme": {}}}),
        applied(),
        {address: "delete" for address in client("globex")},
        order=[(f"{link_of('globex')} (destroy)", f"{stack_of('globex')} (destroy)")],
    ),
    # The ID of the key is not known while the stack changes, and the link must not follow it.
    "client_suspended": case(
        clients(free={"clients": {"acme": {"enabled": False}, "globex": {}}}),
        applied(),
        {stack_of("acme"): "update"},
    ),
    # AWS updates no link: with another key, the link has to be replaced, also when the ID of the key is unknown.
    "client_leaves_its_own_key": case(
        clients(pro={"clients": {"contoso": {}}}),
        applied(),
        {stack_of("contoso"): "create", plan_of("contoso"): "update", link_of("contoso"): "delete_then_create"},
    ),
    "api_renamed": case(
        call(name="store"),
        applied(),
        {
            "aws_api_gateway_rest_api.this": "update",
            **PUBLISHED,
            usage_plan("free"): "update",
            usage_plan("pro"): "update",
            ACCESS_LOG: "create_then_delete",
            permission_of("integration", "orders"): "create_then_delete",
            permission_of("integration", "users"): "create_then_delete",
            permission_of("authorizer", "company"): "create_then_delete",
            LINK: "create_then_delete",
            GROUP: "create_then_delete",
            EGRESS: "create_then_delete",
            INGRESS: "update",
            stack_of("acme"): "delete_then_create",
            stack_of("globex"): "delete_then_create",
            plan_of("acme"): "update",
            plan_of("globex"): "update",
            link_of("acme"): "delete_then_create",
            link_of("globex"): "delete_then_create",
        },
    ),
}
