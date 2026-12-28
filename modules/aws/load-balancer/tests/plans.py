"""What the module does to a load balancer that already exists, planned with the real provider by check:plans.

The state is the one of version 1.0.0, so a new version of the module that changes an existing load
balancer turns a case red.
"""

ACCOUNT = "123456789012"
BALANCING = f"arn:aws:elasticloadbalancing:ca-central-1:{ACCOUNT}"
ARN = f"{BALANCING}:loadbalancer/app/CASE/1111111111111111"
HTTPS_ARN = f"{BALANCING}:listener/app/CASE/1111111111111111/2222222222222222"
HTTP_ARN = f"{BALANCING}:listener/app/CASE/1111111111111111/3333333333333333"
CERTIFICATE = f"arn:aws:acm:ca-central-1:{ACCOUNT}:certificate/11111111-1111-1111-1111-111111111111"
WEB_ACL = f"arn:aws:wafv2:ca-central-1:{ACCOUNT}:regional/webacl/%s/11111111-1111-1111-1111-111111111111"

ALB = "aws_lb.this"
ASSOCIATION = "aws_wafv2_web_acl_association.this[0]"


def action(kind, **given):
    """The only action of a listener, as the state has it."""
    empty = {name: [] for name in ("authenticate_cognito", "authenticate_oidc", "fixed_response", "forward", "jwt_validation", "redirect")}
    return [empty | given | {"type": kind, "order": 1}]


def listener(arn, port, protocol, default_action, **given):
    found = {"arn": arn, "id": arn, "load_balancer_arn": ARN, "port": port, "protocol": protocol, "default_action": default_action}
    return found | {"region": "ca-central-1", "tags": {}, "tags_all": {}} | given


# A load balancer of version 1.0.0, with both listeners.
NOW = {
    ALB: {
        "arn": ARN,
        "id": ARN,
        "name": "CASE",
        "load_balancer_type": "application",
        "internal": True,
        "ip_address_type": "ipv4",
        "region": "ca-central-1",
        "subnets": ["subnet-1", "subnet-2"],
        "security_groups": ["sg-1"],
        "enable_deletion_protection": True,
        "access_logs": [{"bucket": "", "enabled": False}],
        "connection_logs": [{"bucket": "", "enabled": False}],
        "health_check_logs": [{"bucket": "", "enabled": False}],
        "client_keep_alive": 3600,
        "desync_mitigation_mode": "defensive",
        "drop_invalid_header_fields": True,
        "enable_http2": True,
        "enable_tls_version_and_cipher_suite_headers": False,
        "enable_waf_fail_open": False,
        "enable_xff_client_port": False,
        "enable_zonal_shift": False,
        "idle_timeout": 60,
        "ipam_pools": [],
        "minimum_load_balancer_capacity": [],
        "preserve_host_header": False,
        "xff_header_processing_mode": "append",
        "tags": {},
        "tags_all": {},
    },
    "aws_lb_listener.https[0]": listener(
        HTTPS_ARN,
        443,
        "HTTPS",
        action("fixed-response", fixed_response=[{"content_type": "text/plain", "status_code": "404"}]),
        certificate_arn=CERTIFICATE,
        ssl_policy="ELBSecurityPolicy-TLS13-1-2-Res-PQ-2025-09",
    ),
    "aws_lb_listener.http[0]": listener(
        HTTP_ARN,
        80,
        "HTTP",
        action("redirect", redirect=[{"host": "#{host}", "path": "/#{path}", "port": "443", "protocol": "HTTPS", "query": "#{query}", "status_code": "HTTP_301"}]),
    ),
}


def filtered_by(name):
    """The load balancer with the association of a web ACL."""
    web_acl = WEB_ACL % name
    return NOW | {ASSOCIATION: {"id": f"{web_acl},{ARN}", "region": "ca-central-1", "resource_arn": ARN, "web_acl_arn": web_acl}}


CALL = f"""
name               = "CASE"
type               = "application"
subnet_ids         = ["subnet-1", "subnet-2"]
security_group_ids = ["sg-1"]
https              = {{ certificate_arn = "{CERTIFICATE}" }}
http               = {{}}
"""
WITH_PORTAL = CALL + f'web_acl = {{ arn = "{WEB_ACL % "portal"}" }}'
FAILING_OPEN = CALL + f'web_acl = {{ arn = "{WEB_ACL % "portal"}", fail_open = true }}'
# The scope of a CloudFront distribution, which only exists in us-east-1.
OF_CLOUDFRONT = CALL + f'web_acl = {{ arn = "arn:aws:wafv2:us-east-1:{ACCOUNT}:global/webacl/portal/11111111-1111-1111-1111-111111111111" }}'
# Stands for a service in the same configuration, such as one of ecs-service: something that has
# create_before_destroy and reads a listener. Terraform then forces it on all that the listener waits
# for, even with no instance. The first brace closes the call, and the plan closes the resource.
WITH_A_SERVICE = (
    WITH_PORTAL
    + """
}

resource "terraform_data" "CASE" {
  count = 0

  input = module.CASE.https_listener_arn

  lifecycle {
    create_before_destroy = true
  }
"""
)

# The names have hyphens because a load balancer takes no underscore.
CASES = {
    "unchanged": case(CALL, NOW),
    "first-web-acl": case(WITH_PORTAL, NOW, {ASSOCIATION: "create"}),
    "same-web-acl": case(WITH_PORTAL, filtered_by("portal")),
    # The other order would remove the new one: AWS takes only the load balancer to undo an association.
    "another-web-acl": case(WITH_PORTAL, filtered_by("old"), {ASSOCIATION: "delete_then_create"}),
    "another-web-acl-with-a-service": case(WITH_A_SERVICE, filtered_by("old"), {ASSOCIATION: "delete_then_create"}),
    "web-acl-leaves": case(CALL, filtered_by("portal"), {ASSOCIATION: "delete"}),
    "fail-open": case(FAILING_OPEN, filtered_by("portal"), {ALB: "update"}),
    "web-acl-of-cloudfront": case(OF_CLOUDFRONT, refused="REGIONAL scope"),
}
