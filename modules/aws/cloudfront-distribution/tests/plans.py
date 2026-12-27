"""What the module does to a distribution that already exists, planned with the real provider by check:plans.

Most of these cases guard something that the provider plans wrong or does not plan at all, or that AWS
refuses to change in place. When one turns red after a new version of the provider, see whether the
module still needs its way around it. The last case is about a value that is only known at the apply,
which a unit test cannot pass to the module.
"""

import copy
import hashlib
import json
import subprocess
import tempfile
from pathlib import Path

ACCOUNT = "123456789012"
BUCKET = "site.s3.ca-central-1.amazonaws.com"
DISTRIBUTION = "aws_cloudfront_distribution.this"
VPC_ORIGIN = 'aws_cloudfront_vpc_origin.this["app"]'
SWAP = 'terraform_data.vpc_origin["app"]'
UPDATED = {DISTRIBUTION: "update"}

OPTIMIZED = "658327ea-f89d-4fab-a63d-7e88639e58f6"
DISABLED = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
ALL_VIEWER = "216adef6-5c7f-47e4-b989-5492eafa07d3"
ALL_VIEWER_EXCEPT_HOST = "b689b0a8-53d0-40ab-baf2-68738e2966ac"
SECURITY_HEADERS = "67f7725c-6f97-4210-82d7-5512b31e9d03"
READ = ["GET", "HEAD"]
EVERY = ["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]


def behavior(origin, path=None, **changed):
    found = {
        "allowed_methods": READ,
        "cached_methods": READ,
        "cache_policy_id": OPTIMIZED,
        "compress": True,
        "connection_function_association": [],
        "default_ttl": 0,
        "field_level_encryption_id": "",
        "forwarded_values": [],
        "function_association": [],
        "grpc_config": [{"enabled": False}],
        "lambda_function_association": [],
        "max_ttl": 0,
        "min_ttl": 0,
        "origin_request_policy_id": "",
        "realtime_log_config_arn": "",
        "response_headers_policy_id": SECURITY_HEADERS,
        "smooth_streaming": False,
        "target_origin_id": origin,
        "trusted_key_groups": [],
        "trusted_signers": [],
        "viewer_protocol_policy": "redirect-to-https",
    }
    return found | ({"path_pattern": path} if path else {}) | changed


def origin(name, domain, **changed):
    return {
        "connection_attempts": 3,
        "connection_timeout": 10,
        "custom_header": [],
        "custom_origin_config": [],
        "domain_name": domain,
        "origin_access_control_id": "",
        "origin_id": name,
        "origin_path": "",
        "origin_shield": [],
        "response_completion_timeout": 0,
        "s3_origin_config": [],
        "vpc_origin_config": [],
    } | changed


SITE = origin("site", BUCKET, origin_access_control_id="E2OAC")
API = origin(
    "api",
    "api.example.com",
    custom_origin_config=[
        {
            "http_port": 80,
            "https_port": 443,
            "ip_address_type": "",
            "origin_keepalive_timeout": 5,
            "origin_mtls_config": [],
            "origin_protocol_policy": "https-only",
            "origin_read_timeout": 30,
            "origin_ssl_protocols": ["TLSv1.2"],
        }
    ],
)
API_BEHAVIOR = behavior(
    "api", "/api/*", allowed_methods=EVERY, cache_policy_id=DISABLED, origin_request_policy_id=ALL_VIEWER_EXCEPT_HOST
)


APP = origin(
    "app",
    "internal-shop.ca-central-1.elb.amazonaws.com",
    vpc_origin_config=[
        {"origin_keepalive_timeout": 5, "origin_read_timeout": 30, "owner_account_id": "", "vpc_origin_id": "vo_1"}
    ],
)
APP_BEHAVIOR = behavior(
    "app", "/app/*", allowed_methods=EVERY, cache_policy_id=DISABLED, origin_request_policy_id=ALL_VIEWER
)

# The name of the VPC origin ends in a hash of what it points to, as jsonencode writes it. check:plans only puts the
# name of each case in place of CASE later, so the load balancer has a name of its own.
BALANCER = f"arn:aws:elasticloadbalancing:ca-central-1:{ACCOUNT}:loadbalancer/app/shop/0123456789abcdef"
ENDPOINT = {"arn": BALANCER, "http_port": 80, "https_port": 443, "protocol": "http-only"}
VPC_ORIGIN_NAME = f"CASE-app-{hashlib.sha256(json.dumps(ENDPOINT, separators=(',', ':')).encode()).hexdigest()[:4]}"


def distribution(**changed):
    """A distribution with the defaults of the module and the origins of ARGUMENTS."""
    return copy.deepcopy(
        {
            "schema_version": 1,
            "id": "E1DIST",
            "arn": f"arn:aws:cloudfront::{ACCOUNT}:distribution/E1DIST",
            "aliases": [],
            "anycast_ip_list_id": "",
            "cache_tag_config": [],
            "caller_reference": "terraform-1",
            "comment": "CASE",
            "connection_function_association": [],
            "continuous_deployment_policy_id": "",
            "custom_error_response": [],
            "default_cache_behavior": [behavior("site")],
            "default_root_object": "index.html",
            "domain_name": "d1.cloudfront.net",
            "enabled": True,
            "etag": "E1",
            "hosted_zone_id": "Z2FDTNDATAQYW2",
            "http_version": "http2and3",
            "in_progress_validation_batches": 0,
            "is_ipv6_enabled": True,
            "last_modified_time": "2026-01-01 00:00:00 +0000 UTC",
            "logging_config": [],
            "logging_v1_enabled": False,
            "ordered_cache_behavior": [API_BEHAVIOR],
            "origin": [SITE, API],
            "origin_group": [],
            "price_class": "PriceClass_All",
            "restrictions": [{"geo_restriction": [{"locations": [], "restriction_type": "none"}]}],
            "retain_on_delete": False,
            "staging": False,
            "status": "Deployed",
            "tags": {},
            "tags_all": {},
            "trusted_key_groups": [],
            "trusted_signers": [],
            "viewer_certificate": [
                {
                    "acm_certificate_arn": "",
                    "cloudfront_default_certificate": True,
                    "iam_certificate_id": "",
                    "minimum_protocol_version": "TLSv1",
                    "ssl_support_method": "",
                }
            ],
            "viewer_mtls_config": [],
            "wait_for_deployment": True,
            "web_acl_id": "",
        }
        | changed
    )


def state(**changed):
    return {
        'aws_cloudfront_origin_access_control.this["site"]': {
            "id": "E2OAC",
            "arn": f"arn:aws:cloudfront::{ACCOUNT}:origin-access-control/E2OAC",
            "name": "CASE-site",
            "description": "Reads the bucket of the origin site for the distribution CASE",
            "etag": "E1",
            "origin_access_control_origin_type": "s3",
            "signing_behavior": "always",
            "signing_protocol": "sigv4",
        },
        DISTRIBUTION: distribution(**changed),
    }


def state_with_a_load_balancer():
    """state() with one more origin, a load balancer over HTTP on /app/*, and its VPC origin."""
    swap_type = ["object", {"arn": "string", "http_port": "number", "https_port": "number", "name": "string", "protocol": "string"}]
    swap = {"type": swap_type, "value": ENDPOINT | {"name": VPC_ORIGIN_NAME}}
    return state() | {
        DISTRIBUTION: distribution(origin=[SITE, API, APP], ordered_cache_behavior=[APP_BEHAVIOR, API_BEHAVIOR]),
        SWAP: {"id": "swap", "input": swap, "output": swap, "triggers_replace": None},
        VPC_ORIGIN: {
            "id": "vo_1",
            "arn": f"arn:aws:cloudfront::{ACCOUNT}:vpcorigin/vo_1",
            "etag": "E1",
            "tags": {},
            "tags_all": {},
            "timeouts": {"create": "30m", "delete": None, "update": None},
            "vpc_origin_endpoint_config": [
                {
                    "arn": BALANCER,
                    "http_port": 80,
                    "https_port": 443,
                    "name": VPC_ORIGIN_NAME,
                    "origin_protocol_policy": "http-only",
                    "origin_ssl_protocols": [{"items": ["TLSv1.2"], "quantity": 1}],
                }
            ],
        },
    }


CERTIFICATE = f"arn:aws:acm:us-east-1:{ACCOUNT}:certificate/00000000-0000-0000-0000-000000000000"
DOMAIN = f"""
  aliases     = ["example.com"]
  certificate = {{ arn = "{CERTIFICATE}" }}
"""


def alias_record(kind):
    """The alias record of example.com to the distribution, as the provider reads it."""
    return {
        "schema_version": 2,
        "id": f"Z1_example.com_{kind}",
        "zone_id": "Z1",
        "name": "example.com",
        "fqdn": "example.com",
        "type": kind,
        "ttl": 0,
        "records": [],
        "alias": [{"evaluate_target_health": False, "name": "d1.cloudfront.net", "zone_id": "Z2FDTNDATAQYW2"}],
        "multivalue_answer_routing_policy": False,
        "health_check_id": "",
        "set_identifier": "",
    }


def state_with_a_domain():
    """state() with example.com on its certificate, and the records of the domain."""
    certificate = {
        "acm_certificate_arn": CERTIFICATE,
        "cloudfront_default_certificate": False,
        "iam_certificate_id": "",
        "minimum_protocol_version": "TLSv1.2_2025",
        "ssl_support_method": "sni-only",
    }
    records = {f'aws_route53_record.this["example.com {kind}"]': alias_record(kind) for kind in ("A", "AAAA")}
    return state(aliases=["example.com"], viewer_certificate=[certificate]) | records


def call(behaviors="", origins="", more=""):
    return f"""
  name = "CASE"
  origins = {{
    site = {{ s3 = {{ arn = "arn:aws:s3:::site", bucket_regional_domain_name = "{BUCKET}" }} }}
    api  = {{ http = {{ host = "api.example.com" }} }}
    {origins}
  }}
  default_behavior = {{ origin = "site" }}
  behaviors = [
    {behaviors}
    {{ path = "/api/*", origin = "api" }},
  ]
  access_logs = {{ enabled = false }}
  {more}
"""


def call_with_a_load_balancer(more=""):
    """call() with the load balancer of state_with_a_load_balancer, and what else its origin takes."""
    balancer = f"""app = {{
      load_balancer = {{ arn = "{BALANCER}", dns_name = "internal-shop.ca-central-1.elb.amazonaws.com" }}
      protocol      = "http"
      {more}
    }}"""
    return call(behaviors='{ path = "/app/*", origin = "app" },', origins=balancer)


ANSWERS = "function handler(event) { return event.response; }"


def request_code(**asked):
    """The function that the module writes for a path that asks for this, rendered by terraform console."""
    values = {"imports": [], "code": None, "hosts": {}, "paths": {}, "pages": None, "trailing_slash": None, "strip_prefix": None, "spa_index": None}
    literal = json.dumps(json.dumps(values | asked)).replace("${", "$${").replace("%{", "%%{")
    template = json.dumps(str(Path(__file__).parents[1] / "viewer-request.js.tftpl"))
    with tempfile.TemporaryDirectory() as directory:
        printed = subprocess.run(
            ["terraform", "console"],
            input=f"jsonencode(templatefile({template}, jsondecode({literal})))",
            cwd=directory,
            capture_output=True,
            text=True,
            check=True,
        ).stdout
    return json.loads(json.loads(printed))


def function(name, event, code):
    return {
        "id": name,
        "arn": f"arn:aws:cloudfront::{ACCOUNT}:function/{name}",
        "code": code,
        "comment": f"Viewer {event} of the distribution CASE",
        "etag": "E1",
        "key_value_store_associations": None,
        "live_stage_etag": "E1",
        "name": name,
        "publish": True,
        "runtime": "cloudfront-js-2.0",
        "status": "UNASSOCIATED",
        "tags": {},
        "tags_all": {},
    }


def associated(event, name):
    return [{"event_type": f"viewer-{event}", "function_arn": f"arn:aws:cloudfront::{ACCOUNT}:function/{name}"}]


DOCS = behavior("site", "/docs/*", function_association=associated("request", "CASE-docs-61d3"))
DOWNLOADS = behavior("site", "/downloads/*", function_association=associated("response", "CASE-downloads-d983-response"))
FUNCTION_PATHS = f"""
    {{ path = "/docs/*", origin = "site", pages = "directory" }},
    {{ path = "/downloads/*", origin = "site", viewer_response = {{ code = "{ANSWERS}" }} }},
"""


def state_with_functions():
    return state() | {
        'aws_cloudfront_function.request["docs-61d3"]': function("CASE-docs-61d3", "request", request_code(pages="directory")),
        'aws_cloudfront_function.response["downloads-d983"]': function("CASE-downloads-d983-response", "response", ANSWERS),
        DISTRIBUTION: distribution(ordered_cache_behavior=[DOCS, DOWNLOADS, API_BEHAVIOR]),
    }


CASES = {
    "unchanged": case(call(), state()),
    "unchanged_with_a_load_balancer": case(call_with_a_load_balancer(), state_with_a_load_balancer()),
    # AWS refuses to change a VPC origin that a distribution uses, so another one takes its place, and the new one is
    # made before the old one, still in use until the distribution moves, goes.
    "port_of_the_load_balancer": case(
        call_with_a_load_balancer("port = 8080"),
        state_with_a_load_balancer(),
        changes=UPDATED | {SWAP: "update", VPC_ORIGIN: "create_then_delete"},
    ),
    # What the VPC origin does not have leaves it alone.
    "header_for_the_load_balancer": case(
        call_with_a_load_balancer('headers = { X-Origin = "a" }'), state_with_a_load_balancer(), changes=UPDATED
    ),
    # A path before the others moves them down the list, and the distribution alone changes.
    "behavior_before_the_others": case(call(behaviors='{ path = "/new/*", origin = "site" },'), state(), changes=UPDATED),
    "unchanged_functions": case(call(behaviors=FUNCTION_PATHS), state_with_functions()),
    # The key of a path comes from the path, and not from its position: its function stays as it is.
    "behavior_before_the_functions": case(
        call(behaviors='{ path = "/new/*", origin = "site" },' + FUNCTION_PATHS), state_with_functions(), changes=UPDATED
    ),
    # The provider keeps the key groups of before when the empty list is not written.
    "signed_links_off": case(
        call(), state(default_cache_behavior=[behavior("site", trusted_key_groups=["K1"])]), changes=UPDATED
    ),
    # The same with the countries. AWS never returns countries without a restriction: the state has them alone, so that
    # the plan shows whether the empty list reaches the provider.
    "countries_off": case(
        call(),
        state(restrictions=[{"geo_restriction": [{"locations": ["KP"], "restriction_type": "none"}]}]),
        changes=UPDATED,
    ),
    "unchanged_with_a_domain": case(
        call(more=DOMAIN + 'zone_ids = { "example.com" = "Z1" }'), state_with_a_domain()
    ),
    # The ID of a zone created in the same apply is not known at its first plan, and every record is planned anyway.
    "zone_known_only_at_the_apply": case(
        call(more=DOMAIN + 'zone_ids = { "example.com" = module.CASE.arn }'),
        changes={'aws_cloudfront_origin_access_control.this["site"]': "create", DISTRIBUTION: "create"}
        | {f'aws_route53_record.this["example.com {kind}"]': "create" for kind in ("A", "AAAA")},
    ),
}
