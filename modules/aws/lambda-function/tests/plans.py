"""What a change does to a function that already exists, planned with the real provider by check:plans.

In the cases of the network, the code in the state is not the one of the call, so every plan updates
the function. What they prove is that joining, leaving or changing a network never recreates it.

The cases of the package prove what makes a zip that is ready update the function: another content or
another path, and nothing else.
"""

import base64
import hashlib
import json
from pathlib import Path

ACCOUNT = "123456789012"
ROLE = f"arn:aws:iam::{ACCOUNT}:role/CASE"
FUNCTION = "aws_lambda_function.this"
GROUP = "aws_security_group.this[0]"
RULE = 'aws_vpc_security_group_egress_rule.this["database"]'
SUBNETS = ["subnet-a", "subnet-b"]

PACKAGE = Path(__file__).parent / "package.zip"
PACKAGE_SHA256 = base64.b64encode(hashlib.sha256(PACKAGE.read_bytes()).digest()).decode()

SETTINGS = f"""
  name     = "CASE"
  runtime  = "python3.14"
  handler  = "handler.handle"
  role_arn = "{ROLE}"
"""
OUTSIDE = f"""{SETTINGS}
  source_dir = {json.dumps(str(Path(__file__).parent / "source"))}
"""
READY = f"""{SETTINGS}
  package_file = {json.dumps(str(PACKAGE))}
"""


def inside(vpc_id):
    return f"""{OUTSIDE}
  vpc = {{
    subnet_ids = {json.dumps(SUBNETS)}
    security_group = {{
      vpc_id       = "{vpc_id}"
      egress_rules = {{ database = {{ ip_protocol = "tcp", from_port = 5432, to_port = 5432, cidr_ipv4 = "10.0.0.0/16" }} }}
    }}
  }}
"""


def function(vpc_config=(), filename=None, code_sha256="the code that is deployed"):
    return {
        "aws_cloudwatch_log_group.this": {
            "id": "/aws/lambda/CASE",
            "name": "/aws/lambda/CASE",
            "name_prefix": "",
            "arn": f"arn:aws:logs:ca-central-1:{ACCOUNT}:log-group:/aws/lambda/CASE",
            "region": "ca-central-1",
            "retention_in_days": 30,
            "kms_key_id": "",
            "log_group_class": "STANDARD",
            "deletion_protection_enabled": False,
            "skip_destroy": False,
            "tags": {},
            "tags_all": {},
        },
        FUNCTION: {
            "id": "CASE",
            "function_name": "CASE",
            "description": "",
            "arn": f"arn:aws:lambda:ca-central-1:{ACCOUNT}:function:CASE",
            "role": ROLE,
            "runtime": "python3.14",
            "handler": "handler.handle",
            "package_type": "Zip",
            "filename": filename,
            "code_sha256": code_sha256,
            "architectures": ["x86_64"],
            "layers": [],
            "timeout": 60,
            "memory_size": 128,
            "publish": False,
            "reserved_concurrent_executions": -1,
            "skip_destroy": False,
            "vpc_config": list(vpc_config),
            "region": "ca-central-1",
            "tags": {},
            "tags_all": {},
        },
    }


def in_the_network():
    vpc_config = {
        "vpc_id": "vpc-main",
        "subnet_ids": SUBNETS,
        "security_group_ids": ["sg-own"],
        "ipv6_allowed_for_dual_stack": False,
    }
    return function([vpc_config]) | {
        GROUP: {
            "schema_version": 1,
            "id": "sg-own",
            "name": "CASE",
            "name_prefix": "",
            "description": "Lambda function of the same name",
            "vpc_id": "vpc-main",
            "ingress": [],
            "egress": [],
            "revoke_rules_on_delete": False,
            "region": "ca-central-1",
            "tags": {},
            "tags_all": {},
        },
        RULE: {
            "id": "sgr-database",
            "security_group_rule_id": "sgr-database",
            "arn": f"arn:aws:ec2:ca-central-1:{ACCOUNT}:security-group-rule/sgr-database",
            "security_group_id": "sg-own",
            "description": None,
            "ip_protocol": "tcp",
            "from_port": 5432,
            "to_port": 5432,
            "cidr_ipv4": "10.0.0.0/16",
            "cidr_ipv6": None,
            "prefix_list_id": None,
            "referenced_security_group_id": None,
            "region": "ca-central-1",
            "tags": None,
            "tags_all": {},
        },
    }


CASES = {
    "joins-a-network": case(  # noqa: F821
        inside("vpc-main"), function(), {FUNCTION: "update", GROUP: "create", RULE: "create"}
    ),
    "stays-in-the-network": case(inside("vpc-main"), in_the_network(), {FUNCTION: "update"}),  # noqa: F821
    "leaves-the-network": case(  # noqa: F821
        OUTSIDE, in_the_network(), {FUNCTION: "update", GROUP: "delete", RULE: "delete"}
    ),
    "moves-to-another-network": case(  # noqa: F821
        inside("vpc-other"), in_the_network(), {FUNCTION: "update", GROUP: "replace", RULE: "replace"}
    ),
    "keeps-the-package": case(READY, function(filename=str(PACKAGE), code_sha256=PACKAGE_SHA256)),  # noqa: F821
    "gets-another-package": case(READY, function(filename=str(PACKAGE)), {FUNCTION: "update"}),  # noqa: F821
    "renames-the-package": case(  # noqa: F821
        READY, function(filename="packages/another-name.zip", code_sha256=PACKAGE_SHA256), {FUNCTION: "update"}
    ),
    "leaves-the-directory-for-a-package": case(  # noqa: F821
        READY, function(filename="../../.terraform/package/CASE.zip"), {FUNCTION: "update"}
    ),
}
