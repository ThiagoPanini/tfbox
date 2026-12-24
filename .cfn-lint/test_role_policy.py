"""What cfn-lint does not know about the policies of infra/test-role/template.yaml."""

import json
import re
from itertools import product

from cfnlint.rules import CloudFormationLintRule, RuleMatch

# Of a managed policy, without counting whitespace.
MAX_SIZE = 6144
ACCOUNT = "123456789012"
# What an Allow may give, as pairs of action and resource. Each pair after the
# first is an exception to the confinement by prefix: a new one is a change of the
# security boundary of the project.
ALLOWED = (
    (r".+", r"[^*?]*[:/]tfbox-test-\*"),
    (r"[a-z0-9-]+:(List|Describe)[A-Za-z]+", r".+"),
    (r"iam:GetPolicy(Version)?", r"arn:aws:iam::aws:policy/\*"),
    (
        r"iam:CreateServiceLinkedRole",
        rf"arn:aws:iam::{ACCOUNT}:role/aws-service-role/ecs\.amazonaws\.com/AWSServiceRoleForECS\*",
    ),
)


def as_list(value):
    return value if isinstance(value, list) else [value]


class TestRolePolicies(CloudFormationLintRule):
    id = "E9001"
    shortdesc = "Policies of the test role fit in IAM and only reach the resources of the tests"
    description = shortdesc
    tags = ["iam"]

    def match(self, cfn):
        matches = []
        for name, resource in cfn.get_resources("AWS::IAM::ManagedPolicy").items():
            path = ["Resources", name, "Properties", "PolicyDocument"]
            policy = self.resolve(resource["Properties"]["PolicyDocument"], cfn)
            size = len("".join(json.dumps(policy).split()))
            print(f"{name}: {size} characters, of {MAX_SIZE}")
            if size > MAX_SIZE:
                matches.append(RuleMatch(path, f"{name} has {size} characters, more than the {MAX_SIZE} that IAM accepts"))
            for index, statement in enumerate(policy["Statement"]):
                if statement["Effect"] != "Allow":
                    continue
                # NotAction and NotResource give everything but what they list.
                pairs = product(as_list(statement.get("Action", "*")), as_list(statement.get("Resource", "*")))
                for action, arn in pairs:
                    if not any(re.fullmatch(a, action) and re.fullmatch(r, arn) for a, r in ALLOWED):
                        message = f"{statement['Sid']} allows {action} on {arn}, which is not only of the tests"
                        matches.append(RuleMatch([*path, "Statement", index], message))
        return matches

    def resolve(self, node, cfn):
        """The policy as IAM receives it."""
        if isinstance(node, list):
            return [self.resolve(item, cfn) for item in node]
        if not isinstance(node, dict):
            return node
        if "Fn::Sub" in node:
            return node["Fn::Sub"].replace("${AWS::Partition}", "aws").replace("${AWS::AccountId}", ACCOUNT)
        if "Ref" in node:
            policy = cfn.get_resources("AWS::IAM::ManagedPolicy")[node["Ref"]]
            return f"arn:aws:iam::{ACCOUNT}:policy/{policy['Properties']['ManagedPolicyName']}"
        return {key: self.resolve(value, cfn) for key, value in node.items()}
