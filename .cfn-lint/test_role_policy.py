"""What cfn-lint does not know about infra/test-role/template.yaml: its policies, and how apply.sh sends it."""

import json
import re
import subprocess
from itertools import product
from pathlib import Path

import yaml
from cfnlint.decode import cfn_yaml
from cfnlint.rules import CloudFormationLintRule, RuleMatch

# Of a managed policy, without counting whitespace.
MAX_SIZE = 6144
# Of a template that cloudformation deploy sends without a bucket, in bytes.
MAX_SENT = 51200
# What writes the template as apply.sh sends it, which runs it too.
SHRINK = Path(__file__).resolve().parents[1] / "infra/test-role/shrink.awk"
ACCOUNT = "123456789012"
# The logical name of the permissions boundary of the roles of the tests.
BOUNDARY = "TestRoleBoundary"
# Samples of the parameters that name the default VPC of the test region.
DEFAULT_VPC = "vpc-00000000000000000"
PARAMETERS = {"DefaultVpcId": DEFAULT_VPC, "DefaultSubnets": [f"*subnet-0000000000000000{n}" for n in range(4)]}
DEFAULT_VPC_ARN = f"arn:aws:ec2:ca-central-1:{ACCOUNT}:vpc/{DEFAULT_VPC}"
# What the role creates to make a network, besides a security group.
NETWORK_CREATIONS = [
    "AllocateAddress",
    "CreateFlowLogs",
    "CreateInternetGateway",
    "CreateNatGateway",
    "CreateRouteTable",
    "CreateSubnet",
    "CreateVpc",
    "CreateVpcEndpoint",
]
# What an Allow may give, as pairs of action and resource. Each pair after the
# first is an exception to the confinement by prefix: a new one is a change of the
# security boundary of the project.
ALLOWED = (
    (r".+", r"[^*?]*[:/]tfbox-test-\*"),
    # Not a list of distributions, which shows the headers that each one sends to its
    # origins, where a secret usually goes. IAM takes the name of an action in any case.
    (r"(?!(?i:cloudfront:ListDistributions))[a-z0-9-]+:(List|Describe)[A-Za-z]+", r".+"),
    # A read, which Lambda makes with the permissions of whoever attaches a function.
    (r"ec2:GetSecurityGroupsForVpc", r"\*"),
    (r"iam:GetPolicy(Version)?", r"arn:aws:iam::aws:policy/\*"),
    # AWS fixes what these can do, and only the service of each one assumes it.
    (
        r"iam:CreateServiceLinkedRole",
        rf"arn:aws:iam::{ACCOUNT}:role/aws-service-role/(ecs\.amazonaws\.com/AWSServiceRoleForECS\*"
        r"|ecs\.application-autoscaling\.amazonaws\.com/AWSServiceRoleForApplicationAutoScaling_ECSService"
        r"|vpcorigin\.cloudfront\.amazonaws\.com/AWSServiceRoleForCloudFrontVPCOrigin)",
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
    # needs one to write the log of the queries of a zone, and AWS may need one to
    # deliver the log of an API.
    (r"logs:(Put|Delete)ResourcePolicy", r"\*"),
    # An operation of Cloud Map is known only by its id, and takes no condition. It
    # only reads how a creation, a change or a deletion went.
    (r"servicediscovery:GetOperation", r"\*"),
    # An origin access control and a response headers policy have only an id in their
    # ARN, and take no condition, so these reach every one of the account. AWS refuses
    # to delete one that a distribution uses.
    (r"cloudfront:Create(OriginAccessControl|ResponseHeadersPolicy)", r"\*"),
    (r"cloudfront:(Get|Delete)OriginAccessControl", rf"arn:aws:cloudfront::{ACCOUNT}:origin-access-control/\*"),
    (r"cloudfront:(Get|Delete)ResponseHeadersPolicy", rf"arn:aws:cloudfront::{ACCOUNT}:response-headers-policy/\*"),
    # AWS makes one of these groups for each version of an engine and lets nobody
    # change them. It checks a database, and a cluster, without options against the one
    # of its engine.
    (r"rds:(Create|Modify)DB(Instance|Cluster)", rf"arn:aws:rds:ca-central-1:{ACCOUNT}:og:default:\*"),
    # The same for an instance of Aurora without a parameter group of its own.
    (r"rds:(Create|Modify)DBInstance", rf"arn:aws:rds:ca-central-1:{ACCOUNT}:pg:default\.aurora-\*"),
    # AWS checks a web ACL against the groups of rules that it takes, which only their owner
    # changes. The web ACL itself is confined by its name.
    (
        r"wafv2:(Create|Update)WebACL",
        rf"arn:aws:wafv2:(ca-central-1:{ACCOUNT}:regional|us-east-1:{ACCOUNT}:global)/managedruleset/\*",
    ),
    # To say which web ACL a resource has, AWS also checks this pair of asterisks. It only reads.
    (r"wafv2:GetWebACLForResource", rf"arn:aws:wafv2:ca-central-1:{ACCOUNT}:regional/webacl/\*/\*"),
    # AWS WAF only writes to a log group whose name starts with aws-waf-logs-.
    (r"logs:\*", rf"arn:aws:logs:ca-central-1:{ACCOUNT}:log-group:aws-waf-logs-tfbox-test-\*"),
)
# Some resources have no name in their ARN: a security group, a scalable target, an
# API, a VPC link, a certificate, a namespace or a service of Cloud Map, a
# distribution, a VPC origin, a KeyValueStore, a log delivery, a usage plan, a key
# of a client and a user pool. They are confined
# by the Name tag, as AWS documents it: asked for in the creation, looked at
# in every later action, and never written again. Where AWS cannot tell a creation
# from a later tag, the role can tag what is not of the tests, and the known limits
# in docs/aws-test-role.md say so. The key of a condition is not case-sensitive, so
# aws:TagKeys refuses a tag called "name".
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
# What RDS asks of Secrets Manager with the permissions of who creates a database, as
# Secrets Manager sees it. The role asks for none of it by itself.
THROUGH_A_SERVICE = {"Bool": {"aws:ViaAWSService": "true"}}
# What an Allow may give only under a condition, by a tag, by the name of a record, by
# the region, by the VPC or by who asks, as triples of action, resource and the condition
# that the statement must have.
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
    # What makes a network is confined by the Name tag as a security group is, and the
    # creation carries the tag.
    (rf"ec2:({'|'.join(NETWORK_CREATIONS)})", r".+:ec2:ca-central-1:\d+:\*", GIVES_THE_NAME),
    (r"ec2:CreateTags", r".+:ec2:ca-central-1:\d+:\*", {"StringEquals": {"ec2:CreateAction": NETWORK_CREATIONS}}),
    # A creation is also checked against what it is built on, by the tag of the parent.
    (r"ec2:Create(FlowLogs|NatGateway|Route|RouteTable|Subnet|VpcEndpoint)", r".+:ec2:ca-central-1:\d+:\*", HAS_THE_NAME),
    # A new VPC brings a security group with no tag, which gets the name of the tests,
    # and never the one of the default VPC.
    (
        r"ec2:CreateTags",
        r".+:security-group/\*",
        GIVES_THE_NAME | {"Null": {"aws:ResourceTag/Name": "true"}, "ArnNotEquals": {"ec2:Vpc": DEFAULT_VPC_ARN}},
    ),
    # A rule of a group is a resource of its own, which AWS only checks when the
    # request gives it tags. Its group is checked apart, by its name.
    (r"ec2:AuthorizeSecurityGroupIngress", r".+:security-group-rule/\*", GIVES_THE_NAME),
    (r"ec2:CreateTags", r".+:security-group-rule/\*", {"StringEquals": {"ec2:CreateAction": "AuthorizeSecurityGroupIngress"}}),
    # Lambda leaves interfaces without a tag. AWS refuses to delete one in use.
    (r"ec2:DeleteNetworkInterface", r".+:network-interface/\*", {"ArnEquals": {"ec2:Vpc": DEFAULT_VPC_ARN}}),
    # No wildcard, which could include an action that writes tags.
    (r"(ec2|application-autoscaling|cloudfront|logs):(?!Create|(?i:\w*tag))[A-Za-z]+", r".+", HAS_THE_NAME),
    (r"route53:ChangeResourceRecordSets", r"arn:aws:route53:::hostedzone/\*", CHANGES_TEST_RECORDS),
    # A log delivery takes no resource. The log of a service is turned on by one, with
    # the permissions of the caller, in the region of the service. The logs also reach
    # us-east-1, where the deliveries are not of the tests.
    (
        r"logs:(Create|Get|Update|Delete)LogDelivery",
        r"\*",
        {"StringEquals": {"aws:RequestedRegion": "ca-central-1"}},
    ),
    # The ARNs of API Gateway have no account. A creation is a POST on the collection,
    # so a domain name is created with the tag too, and confined by its name later.
    (r"apigateway:POST", r".+::/(apis|vpclinks|domainnames)", GIVES_THE_NAME),
    # The tags of everything are under /tags/*, and no key of the resource narrows it:
    # the role can write the tag of the tests on what is not of the tests, and can
    # remove no tag.
    (r"apigateway:(POST|PUT)", r".+::/tags/\*", GIVES_THE_NAME),
    # A permission and not a request, without a condition key: AWS asks for it when a
    # domain name is created with a certificate.
    (r"apigateway:AddCertificateToDomain", r".+::/domainnames", {}),
    # AWS checks the tags of a creation apart, on the collection. It is a permission and
    # not a request: the POST of the creation is what confines it.
    (r"apigateway:TagResource", r".+::/(apis/\*/stages|vpclinks|domainnames)", {}),
    (r"apigateway:(GET|POST|PUT|PATCH|DELETE)", r".+::/(apis|vpclinks)/\*", HAS_THE_NAME),
    (r"apigateway:GET", r".+::/(apis|vpclinks|domainnames|tags/\*)", {}),
    # A REST API, and the plans and the keys of its clients, are confined in the same way.
    (r"apigateway:POST", r".+::/(restapis|usageplans|apikeys)", GIVES_THE_NAME),
    (r"apigateway:POST", rf".+:{ACCOUNT}:/domainnameaccessassociations", GIVES_THE_NAME),
    (r"apigateway:TagResource", r".+::/(restapis(/\*/stages)?|usageplans|apikeys)", {}),
    (r"apigateway:TagResource", rf".+:{ACCOUNT}:/domainnameaccessassociations", {}),
    # Permissions and not requests, without a condition key: AWS asks for them when what is
    # created has a policy of its own.
    (r"apigateway:Update(DomainName|RestApi)Policy", r".+::/(domainnames|restapis)", {}),
    (
        r"apigateway:(GET|POST|PUT|PATCH|DELETE|UpdateRestApiPolicy)",
        r".+::/(restapis|usageplans|apikeys)/\*",
        HAS_THE_NAME,
    ),
    (r"apigateway:GET", rf".+:({ACCOUNT})?:/(restapis|usageplans|apikeys|domainnameaccessassociations)", {}),
    # Cloud Control takes no resource and no condition, and acts with the permissions of the
    # role. The policy that allows it cuts what it reaches: see ONLY_API_GATEWAY.
    (r"cloudformation:((Create|Get|Delete)Resource|GetResourceRequestStatus)", r"\*", {}),
    # The other half of an association is checked against the web ACL, by its name. The one of
    # the stage is checked with no tag of it: AWS refuses apigateway:SetWebACL under that condition.
    (r"wafv2:((Associate|Disassociate)WebACL|GetWebACLForResource)", r".+::/restapis/\*/stages/\*", {}),
    (r"apigateway:SetWebACL", r".+::/restapis/\*/stages/\*", {}),
    (r"cognito-idp:CreateUserPool", r"\*", GIVES_THE_NAME),
    # AWS checks the tags of a new pool apart, on an asterisk in the place of its id. To IAM,
    # ${*} is that asterisk and not a wildcard, so this gives no tag to a pool that exists.
    (r"cognito-idp:TagResource", r".+:userpool/\$\{\*\}", {}),
    (r"cognito-idp:(Delete|Describe|Get)UserPool[A-Za-z]*", r".+:userpool/\*", HAS_THE_NAME),
    # API Gateway gives the name to the log of the executions of a REST API, with its id.
    (r"logs:\*", r".+:log-group:API-Gateway-Execution-Logs_\*", {}),
    # A certificate has only a random id in its ARN.
    (r"acm:ImportCertificate", r".+:certificate/\*", GIVES_THE_NAME),
    # AWS checks the tags of an import apart, on an asterisk in the place of the id. To
    # IAM, ${*} is that asterisk and not a wildcard, so this gives no tag to a
    # certificate that exists.
    (r"acm:AddTagsToCertificate", r".+:certificate/\$\{\*\}", {}),
    (r"acm:(DeleteCertificate|GetCertificate)", r".+:certificate/\*", HAS_THE_NAME),
    # Cloud Map takes no resource to create a namespace or to write a tag, so the role
    # can write the tag of the tests on one that is not of the tests. A service is
    # created by its own tag, in a namespace that is looked at by the one it has.
    (r"servicediscovery:(CreatePrivateDnsNamespace|TagResource)", r"\*", GIVES_THE_NAME),
    (r"servicediscovery:CreateService", r".+:service/\*", GIVES_THE_NAME),
    (r"servicediscovery:(CreateService|(Delete|Get|Update)[A-Za-z]+)", r".+:(namespace|service)/\*", HAS_THE_NAME),
    # The creation of what has no ARN before it exists. A function has its name in the
    # ARN, and later actions look at that.
    (r"cloudfront:Create(Distribution|VpcOrigin|Function|KeyValueStore)", r"\*", GIVES_THE_NAME),
    # AWS checks the tag of a new one apart, on an asterisk in the place of its id. To
    # IAM, ${*} is that asterisk and not a wildcard, so this gives no tag to one that
    # exists.
    (r"cloudfront:TagResource", r".+:(distribution|vpcorigin|key-value-store)/\$\{\*\}", {}),
    # It takes no resource, and shows the ARN and the tags of all that has a tag in the
    # region. A distribution is global, and found in us-east-1.
    (r"tag:GetResources", r"\*", {"StringEquals": {"aws:RequestedRegion": "us-east-1"}}),
    # AWS also checks the creation of a delivery against its source and its destination,
    # which are of the tests by name, and it denied the creation under the conditions below.
    (r"logs:CreateDelivery", r".+:delivery:\*", {"StringLikeIfExists": {"aws:RequestTag/Name": "tfbox-test-*"}}),
    # A delivery has only an id in its ARN, and no key tells its creation apart: one with
    # a name of its own is refused.
    (r"logs:TagResource", r".+:delivery:\*", GIVES_THE_NAME | {"StringLikeIfExists": {"aws:ResourceTag/Name": "tfbox-test-*"}}),
    # The secret of a password that RDS manages has a name of its own, which has nothing
    # of its database. RDS makes it for whoever creates the database, and the role only
    # creates databases of the tests.
    (
        r"secretsmanager:(CreateSecret|TagResource)",
        rf"arn:aws:secretsmanager:ca-central-1:{ACCOUNT}:secret:rds!(db|cluster)-\*",
        THROUGH_A_SERVICE,
    ),
)


# What only the boundary of the roles of the tests may give so: it only narrows what
# their own policies allow. A policy of the role would give it by itself.
ALLOWED_IN_THE_BOUNDARY = (
    # What Lambda asks of the role of a function in a VPC, on every resource. An
    # interface by itself opens nothing.
    (
        r"ec2:((Create|Delete)NetworkInterface|(Assign|Unassign)PrivateIpAddresses)",
        r"\*",
        {"StringEquals": {"aws:RequestedRegion": "ca-central-1"}},
    ),
)


# A stack and Cloud Control act with the permissions of the role, through forward access
# sessions, which pass a denial of only what the role asks for itself (aws:ViaAWSService).
# A policy that allows them to do something also denies, that way, all but API Gateway, of
# which the stacks and the resources of the tests are made. AWS names CloudFormation as that
# way, and does not say whether Cloud Control goes by its own name.
THROUGH_CLOUDFORMATION = re.compile(r"(?i)cloudformation:(?!(List|Describe|Get)[A-Za-z]*$).+")
ONLY_API_GATEWAY = {
    "Effect": "Deny",
    "NotAction": "apigateway:*",
    "Resource": "*",
    "Condition": {
        "ForAnyValue:StringEquals": {"aws:CalledVia": ["cloudformation.amazonaws.com", "cloudcontrolapi.amazonaws.com"]}
    },
}


def as_list(value):
    return value if isinstance(value, list) else [value]


def requires(condition, required):
    """Whether a condition has all that is required. More operators and keys only narrow it, and more values open it."""
    return all(
        as_list(condition.get(operator, {}).get(key)) == as_list(value)
        for operator, keys in required.items()
        for key, value in keys.items()
    )


def is_confined(action, arn, condition, allowed_by_condition):
    return any(re.fullmatch(a, action) and re.fullmatch(r, arn) for a, r in ALLOWED) or any(
        re.fullmatch(a, action) and re.fullmatch(r, arn) and requires(condition, required)
        for a, r, required in allowed_by_condition
    )


def reaches_through_cloudformation(statements):
    """Whether what a stack or Cloud Control of the policy makes is not kept to API Gateway."""
    allowed = [action for one in statements if one["Effect"] == "Allow" for action in as_list(one.get("Action", []))]
    kept = any({key: value for key, value in one.items() if key != "Sid"} == ONLY_API_GATEWAY for one in statements)
    return not kept and any(map(THROUGH_CLOUDFORMATION.fullmatch, allowed))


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
            allowed = ALLOWED_BY_CONDITION + (ALLOWED_IN_THE_BOUNDARY if name == BOUNDARY else ())
            for index, statement in enumerate(policy["Statement"]):
                if statement["Effect"] != "Allow":
                    continue
                # NotAction and NotResource give everything but what they list.
                pairs = product(as_list(statement.get("Action", "*")), as_list(statement.get("Resource", "*")))
                for action, arn in pairs:
                    if not is_confined(action, arn, statement.get("Condition", {}), allowed):
                        message = f"{statement['Sid']} allows {action} on {arn}, which is not only of the tests"
                        matches.append(RuleMatch([*path, "Statement", index], message))
            if reaches_through_cloudformation(policy["Statement"]):
                message = f"{name} allows stacks or Cloud Control, and does not deny all but API Gateway through them"
                matches.append(RuleMatch([*path, "Statement"], message))
        return matches

    def resolve(self, node, cfn):
        """The policy as IAM receives it."""
        if isinstance(node, list):
            return [self.resolve(item, cfn) for item in node]
        if not isinstance(node, dict):
            return node
        if "Fn::Sub" in node:
            text = node["Fn::Sub"].replace("${AWS::Partition}", "aws").replace("${AWS::AccountId}", ACCOUNT)
            text = text.replace("${DefaultVpcId}", DEFAULT_VPC)
            # What CloudFormation leaves for IAM to read.
            return text.replace("${!", "${")
        if node.get("Ref") in PARAMETERS:
            return PARAMETERS[node["Ref"]]
        if "Ref" in node:
            policy = cfn.get_resources("AWS::IAM::ManagedPolicy")[node["Ref"]]
            return f"arn:aws:iam::{ACCOUNT}:policy/{policy['Properties']['ManagedPolicyName']}"
        return {key: self.resolve(value, cfn) for key, value in node.items()}


class TestRoleTemplateSent(CloudFormationLintRule):
    id = "E9002"
    shortdesc = "The template of the test role fits in the call that deploys it, as apply.sh sends it"
    description = shortdesc
    tags = ["iam"]

    def match(self, cfn):
        written = Path(cfn.filename).read_text()
        command = ["awk", "-f", str(SHRINK), cfn.filename]
        sent = subprocess.run(command, check=True, stdout=subprocess.PIPE, encoding="utf-8").stdout
        size = len(sent.encode())
        print(f"sent by apply.sh: {size} bytes, of {MAX_SENT}")
        messages = []
        if size > MAX_SENT:
            limit = f"more than the {MAX_SENT} that cloudformation deploy takes"
            messages.append(f"apply.sh sends {size} bytes of the template, {limit}")
        try:
            same = cfn_yaml.loads(sent) == cfn_yaml.loads(written)
        except yaml.YAMLError:
            same = False
        if not same:
            cause = "a value has an empty line, a line that starts with # or an indentation of its own"
            messages.append(f"as apply.sh sends it, the template is not read the same: {cause}")
        return [RuleMatch(["Resources"], message) for message in messages]
