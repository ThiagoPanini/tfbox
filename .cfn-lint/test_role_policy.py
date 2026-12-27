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
    # AWS fixes what these two can do, and only its service assumes them.
    (
        r"iam:CreateServiceLinkedRole",
        rf"arn:aws:iam::{ACCOUNT}:role/aws-service-role/(ecs\.amazonaws\.com/AWSServiceRoleForECS\*"
        r"|ecs\.application-autoscaling\.amazonaws\.com/AWSServiceRoleForApplicationAutoScaling_ECSService)",
    ),
    # Neither takes a resource or a condition. The provider deregisters a task
    # definition to delete it or to replace it.
    (r"ecs:DeregisterTaskDefinition", r"\*"),
    # Without the token there is no login in the registry. It opens nothing that the
    # rest of the policy does not allow.
    (r"ecr:GetAuthorizationToken", r"\*"),
    # A zone, a change and a query logging config of Route 53 have only an id in
    # their ARN, and a zone takes no condition by tag, so these reach every zone of
    # the account. AWS only deletes one that has nothing but its NS and SOA records.
    # A change of records is not here: see ALLOWED_BY_CONDITION.
    (r"route53:(GetHostedZone|DeleteHostedZone|ChangeTagsForResource)", r"arn:aws:route53:::hostedzone/\*"),
    (r"route53:CreateHostedZone", r"\*"),
    (r"route53:GetChange", r"arn:aws:route53:::change/\*"),
    (r"route53:(Create|Get|Delete)QueryLoggingConfig", r"\*"),
    # A resource policy of CloudWatch Logs takes no resource and no condition. Route 53
    # needs one to write the log of the queries of a zone.
    (r"logs:(Put|Delete)ResourcePolicy", r"\*"),
)
# A security group and a scalable target have no name in their ARN, and are
# confined by the Name tag, as AWS documents it: asked for in the creation, looked
# at in every later action, and never written again. The key of a condition is not
# case-sensitive, so aws:TagKeys refuses a tag called "name".
GIVES_THE_NAME = {
    "StringLike": {"aws:RequestTag/Name": "tfbox-test-*"},
    "ForAnyValue:StringEquals": {"aws:TagKeys": "Name"},
}
HAS_THE_NAME = {"StringLike": {"aws:ResourceTag/Name": "tfbox-test-*"}}
# A zone has only an id in its ARN too, and takes no condition by tag. What confines a
# change of records is their names: every test zone ends in .test, a domain reserved
# for tests, which no real public zone uses. ForAllValues also holds for a request
# without the names, so Null refuses that one.
CHANGES_TEST_RECORDS = {
    "Null": {"route53:ChangeResourceRecordSetsNormalizedRecordNames": "false"},
    "ForAllValues:StringLike": {"route53:ChangeResourceRecordSetsNormalizedRecordNames": "*tfbox-test-*.test"},
}
# What an Allow may give only under a condition, by a tag or by the name of a record,
# as triples of action, resource and the condition that the statement must have.
ALLOWED_BY_CONDITION = (
    (r"ec2:CreateSecurityGroup", r".+:security-group/\*", GIVES_THE_NAME),
    # AWS also checks the creation against the VPC, without the tags of the request.
    # This gives nothing by itself: the check against the group is still there.
    (r"ec2:CreateSecurityGroup", r".+:vpc/\*", {}),
    # Only as part of the creation. Otherwise it would take over any group.
    (r"ec2:CreateTags", r".+:security-group/\*", {"StringEquals": {"ec2:CreateAction": "CreateSecurityGroup"}}),
    # It also changes a target that exists, and no key tells a creation apart: a
    # target that has a name already is refused.
    (
        r"application-autoscaling:RegisterScalableTarget",
        r".+:scalable-target/\*",
        GIVES_THE_NAME | {"Null": {"aws:ResourceTag/Name": "true"}},
    ),
    # AWS checks the tag of a new target apart, on an asterisk in the place of its id
    # and without the tags of the request. To IAM, ${*} is that asterisk and not a
    # wildcard, so this gives no tag to a target that exists.
    (r"application-autoscaling:TagResource", r".+:scalable-target/\$\{\*\}", {}),
    # No wildcard, which could include an action that writes tags.
    (r"(ec2|application-autoscaling):(?!Create|(?i:\w*tag))[A-Za-z]+", r".+", HAS_THE_NAME),
    (r"route53:ChangeResourceRecordSets", r"arn:aws:route53:::hostedzone/\*", CHANGES_TEST_RECORDS),
)


def as_list(value):
    return value if isinstance(value, list) else [value]


def requires(condition, required):
    """Whether a condition has all that is required. More operators and keys only narrow it, and more values open it."""
    return all(
        as_list(condition.get(operator, {}).get(key)) == [value]
        for operator, keys in required.items()
        for key, value in keys.items()
    )


def is_confined(action, arn, condition):
    return any(re.fullmatch(a, action) and re.fullmatch(r, arn) for a, r in ALLOWED) or any(
        re.fullmatch(a, action) and re.fullmatch(r, arn) and requires(condition, required)
        for a, r, required in ALLOWED_BY_CONDITION
    )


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
                    if not is_confined(action, arn, statement.get("Condition", {})):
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
            text = node["Fn::Sub"].replace("${AWS::Partition}", "aws").replace("${AWS::AccountId}", ACCOUNT)
            # What CloudFormation leaves for IAM to read.
            return text.replace("${!", "${")
        if "Ref" in node:
            policy = cfn.get_resources("AWS::IAM::ManagedPolicy")[node["Ref"]]
            return f"arn:aws:iam::{ACCOUNT}:policy/{policy['Properties']['ManagedPolicyName']}"
        return {key: self.resolve(value, cfn) for key, value in node.items()}
