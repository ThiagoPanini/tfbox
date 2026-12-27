"""What the network option does to a function that already exists, planned with the real provider by check:plans.

The code in the state is not the one of the call, so every plan updates the function. What the cases
prove is that joining, leaving or changing a network never recreates it.
"""

import json
from pathlib import Path

ACCOUNT = "123456789012"
ROLE = f"arn:aws:iam::{ACCOUNT}:role/CASE"
FUNCTION = "aws_lambda_function.this"
GROUP = "aws_security_group.this[0]"
RULE = 'aws_vpc_security_group_egress_rule.this["database"]'
SUBNETS = ["subnet-a", "subnet-b"]

OUTSIDE = f"""
  name       = "CASE"
  source_dir = {json.dumps(str(Path(__file__).parent / "source"))}
  runtime    = "python3.14"
  handler    = "handler.handle"
  role_arn   = "{ROLE}"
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


def function(vpc_config=()):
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
            "arn": f"arn:aws:lambda:ca-central-1:{ACCOUNT}:function:CASE",
            "role": ROLE,
            "runtime": "python3.14",
            "handler": "handler.handle",
            "package_type": "Zip",
            "code_sha256": "the code that is deployed",
            "architectures": ["x86_64"],
            "layers": [],
            "timeout": 60,
            "memory_size": 128,
            "publish": False,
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
}
