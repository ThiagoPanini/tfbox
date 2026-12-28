"""What the module does to a web ACL that already exists, planned with the real provider by check:plans.

The rules go to the provider as one JSON, which it sends without looking at: it drops an unknown key and says nothing,
and the second plan of the real apply compares the JSON with itself. So problems() checks the rules of every case
against the model of the API that comes with the AWS CLI, and "everything" puts in front of it every option.
"""

import json
import re
import shutil
from pathlib import Path

ACCOUNT = "arn:aws:wafv2:us-east-1:123456789012:global"
MODEL = Path(shutil.which("aws")).resolve().parent / "awscli/botocore/data/wafv2/2019-07-29/service-2.json"
SHAPES = json.loads(MODEL.read_text())["shapes"]
# What AWS says of a few rules of each group: the action of the rule, and the label, whose case is not the one of the name.
GROUPS = {
    "AWSManagedRulesCommonRuleSet": ("core-rule-set", {
        "SizeRestrictions_BODY": ("Block", "SizeRestrictions_Body"),
        "UserAgent_BadBots_HEADER": ("Block", "BadBots_Header"),
        "CrossSiteScripting_BODY": ("Block", "CrossSiteScripting_Body"),
    }),
    "AWSManagedRulesKnownBadInputsRuleSet": ("known-bad-inputs", {
        "Log4JRCE_BODY": ("Block", "Log4JRCE_Body"),
        "NewCVE_BODY": ("Count", "NewCVE_Body"),
    }),
    "AWSManagedRulesAmazonIpReputationList": ("amazon-ip-list", {
        "AWSManagedIPReputationList": ("Block", "AWSManagedIPReputationList"),
        "AWSManagedIPDDoSList": ("Count", "AWSManagedIPDDoSList"),
    }),
    "AWSManagedRulesBotControlRuleSet": ("bot-control", {"CategoryAI": ("Block", "CategoryAI"), "SignalNonBrowserUserAgent": ("Challenge", "SignalNonBrowserUserAgent")}),
}


def answer(operation, request, _):
    if operation == "DescribeManagedRuleGroup":
        namespace, rules = GROUPS.get(request["Name"], ("other", {}))
        prefix = f"awswaf:managed:aws:{namespace}:"
        return {
            "Capacity": 1,
            "AvailableLabels": [{"Name": prefix + label} for _, label in rules.values()],
            "Rules": [{"Name": name, "Action": {action: {}}} for name, (action, _) in rules.items()],
        }


def rule(name, priority, statement, **action):
    visibility = {"CloudWatchMetricsEnabled": True, "MetricName": name, "SampledRequestsEnabled": True}
    return {"Name": name, "Priority": priority, "Statement": statement, "VisibilityConfig": visibility} | action


def managed(name, priority, group):
    return rule(name, priority, {"ManagedRuleGroupStatement": {"VendorName": "AWS", "Name": group}}, OverrideAction={"None": {}})


def protected(kind, keys):
    field = [{"field_type": kind, "field_keys": keys}]
    return {"action": "SUBSTITUTION", "exclude_rate_based_details": False, "exclude_rule_match_details": False, "field": field}


def ip_set(family, *addresses):
    name = f"CASE-office-{family}"
    return {
        "id": family, "arn": f"{ACCOUNT}/ipset/{name}/{family}", "name": name, "region": "us-east-1", "scope": "CLOUDFRONT",
        "ip_address_version": family.upper(), "addresses": list(addresses), "tags": {}, "tags_all": {}, "lock_token": "x",
    }


def web_acl(*own_rules):
    immunity = [{"immunity_time_property": [{"immunity_time": 300}]}]
    rules = [
        *own_rules,
        rule("rate-limit-default", 2000, {"RateBasedStatement": {"Limit": 2000, "EvaluationWindowSec": 300, "AggregateKeyType": "IP"}}, Action={"Block": {}}),
        managed("managed-bad_inputs", 3030, "AWSManagedRulesKnownBadInputsRuleSet"),
        managed("managed-common", 3020, "AWSManagedRulesCommonRuleSet"),
        managed("managed-ip_reputation", 3000, "AWSManagedRulesAmazonIpReputationList"),
    ]
    return {
        "id": "acl", "arn": f"{ACCOUNT}/webacl/CASE/acl", "name": "CASE", "region": "us-east-1", "scope": "CLOUDFRONT",
        "rule_json": json.dumps(rules), "tags": {}, "tags_all": {}, "lock_token": "x", "capacity": 927,
        "default_action": [{"allow": [{"custom_request_handling": []}], "block": []}],
        "captcha_config": immunity, "challenge_config": immunity,
        "visibility_config": [{"cloudwatch_metrics_enabled": True, "metric_name": "CASE", "sampled_requests_enabled": True}],
        "data_protection_config": [{"data_protection": [protected("SINGLE_HEADER", ["authorization"]), protected("SINGLE_HEADER", ["cookie"]), protected("QUERY_STRING", [])]}],
    }


LOG_GROUP = "arn:aws:logs:us-east-1:123456789012:log-group:aws-waf-logs-CASE"
LOGS = {
    "aws_cloudwatch_log_group.this[0]": {
        "id": "aws-waf-logs-CASE", "arn": LOG_GROUP, "name": "aws-waf-logs-CASE", "region": "us-east-1", "retention_in_days": 30, "skip_destroy": False,
        "kms_key_id": "", "log_group_class": "STANDARD", "deletion_protection_enabled": False, "tags": {}, "tags_all": {},
    },
    "aws_wafv2_web_acl_logging_configuration.this[0]": {
        "id": f"{ACCOUNT}/webacl/CASE/acl", "resource_arn": f"{ACCOUNT}/webacl/CASE/acl", "region": "us-east-1", "log_destination_configs": [LOG_GROUP],
        "logging_filter": [{"default_behavior": "DROP", "filter": [{"behavior": "KEEP", "requirement": "MEETS_ANY", "condition": [
            {"action_condition": [{"action": action}], "label_name_condition": []} for action in ("BLOCK", "CAPTCHA", "CHALLENGE", "COUNT")
        ]}]}],
    },
}
ACL, V4, V6 = "aws_wafv2_web_acl.this", 'aws_wafv2_ip_set.this["office-ipv4"]', 'aws_wafv2_ip_set.this["office-ipv6"]'
NEW = {ACL: web_acl()} | LOGS
FROM_OFFICE = {"OrStatement": {"Statements": [{"IPSetReferenceStatement": {"ARN": ip_set(family)["arn"]}} for family in ("ipv4", "ipv6")]}}
WITH_OFFICE = {ACL: web_acl(rule("office", 0, FROM_OFFICE, Action={"Allow": {}})), V4: ip_set("ipv4", "198.51.100.7/32"), V6: ip_set("ipv6")} | LOGS
CALL = 'name = "CASE"\nscope = "CLOUDFRONT"\n'
OFFICE = CALL + 'rules = [{ name = "office", action = "allow", when = { ips = [%s] } }]'
EXCEPTION = CALL + 'exceptions = { uploads = { rules = ["%s"], when = { paths = ["/api/uploads/*"] } } }\n'
# Every option but the lists of addresses, which would hide the rules until they exist: "same_office" has them.
EVERYTHING = CALL + """
managed_rule_groups = {
  sql         = { unless = { paths = ["/health"] }, version = "Version_2.7" }
  anti_ddos   = {}
  bot_control = { rule_actions = { SignalNonBrowserUserAgent = "captcha" }, when = { labels = ["awswaf:managed:aws:amazon-ip-list:"] }, config = jsonencode({ AWSManagedRulesBotControlRuleSet = { InspectionLevel = "TARGETED", EnableMachineLearning = false } }) }
  common      = { rule_actions = { UserAgent_BadBots_HEADER = "count" } }
  bad_inputs  = { count_only = true }
  login       = { name = "AWSManagedRulesATPRuleSet", config = jsonencode({ AWSManagedRulesATPRuleSet = {
      LoginPath         = "/login"
      RequestInspection = { PayloadType = "JSON", UsernameField = { Identifier = "/username" }, PasswordField = { Identifier = "/password" } }
    } }) }
}
exceptions = {
  uploads = { rules = ["SizeRestrictions_BODY", "CrossSiteScripting_BODY"], when = { paths = ["/api/uploads/*", "/api/import"] } }
  cms     = { rules = ["CrossSiteScripting_BODY"], when = { paths = ["/admin/posts/*"], methods = ["POST"] } }
  counted = { rules = ["Log4JRCE_BODY"], when = { hosts = ["*.example.com"] } }
}
rate_limits = {
  default = { requests = 5000, window_seconds = 600, unless = { paths = ["/health"] } }
  login   = { requests = 100, when = { paths = ["/api/auth/*"], methods = ["POST"] }, response = { status_code = 429, body = "Slow down" } }
  robots  = { requests = 10, action = "challenge", when = { "header:User-Agent" = ["*bot*"] } }
}
rules = [
  { name = "office", action = "allow", when = { ip_set_arns = ["arn:aws:wafv2:us-east-1:123456789012:global/ipset/office/11111111-1111-1111-1111-111111111111"] }, request_headers = { office = "yes" } },
  { name = "only-brazil", action = "block", unless = { countries = ["BR"] }, response = { status_code = 451, body = "{}", content_type = "APPLICATION_JSON" } },
  { name = "networks", action = "count", when = { asns = ["64496", "64497"] }, adds_labels = ["hosting"] },
  { name = "many-countries", action = "captcha", when = { countries = [for i in range(60) : element(["BR", "US", "CA"], i)] } },
  { name = "scrapers", action = "challenge", when = { "header:User-Agent" = ["*curl*", "python*"], hosts = ["www.example.com"] }, unless = { paths = ["/feed"], methods = ["GET", "HEAD"] } },
  { name = "anonymous-admin", action = "block", when = { paths = ["/admin/*"], labels = ["awswaf:clientip:network:category:darknet", "awswaf:clientip:network:category:vpn"] } },
  { name = "ai-bots", action = "block", after_managed_rules = true, when = { labels = ["awswaf:managed:aws:bot-control:bot:category:ai"] } },
  { name = "big-query", action = "block", after_managed_rules = true, statement = jsonencode({ SizeConstraintStatement = { FieldToMatch = { QueryString = {} }, ComparisonOperator = "GT", Size = 4096, TextTransformations = [{ Priority = 0, Type = "NONE" }] } }) },
]
client_ip_header   = "CF-Connecting-IP"
body_inspection_kb = 64
tokens             = { domains = ["example.com"], captcha_seconds = 600 }
"""
CASES = {
    "everything": case(EVERYTHING, changes={ACL: "create"} | {address: "create" for address in LOGS}),
    "rehearsal_of_everything": case(EVERYTHING + 'mode = "count"', changes={ACL: "create"} | {address: "create" for address in LOGS}),
    "unchanged": case(CALL, NEW),
    "higher_limit": case(CALL + "rate_limits = { default = { requests = 5000 } }", NEW, {ACL: "update"}),
    "renamed": case(CALL.replace("CASE", "CASE-new"), NEW, {
        ACL: "create_then_delete", "aws_cloudwatch_log_group.this[0]": "delete_then_create", "aws_wafv2_web_acl_logging_configuration.this[0]": "delete_then_create",
    }),
    "same_office": case(OFFICE % '"198.51.100.7"', WITH_OFFICE),
    # The rules keep the two lists, so the plan does not hide them.
    "first_ipv6": case(OFFICE % '"198.51.100.7", "2001:DB8::1/48"', WITH_OFFICE, {V6: "update"}),
    "office_leaves": case(CALL, WITH_OFFICE, {ACL: "update", V4: "delete", V6: "delete"}),
    "exception": case(EXCEPTION % "SizeRestrictions_BODY", NEW, {ACL: "update"}),
    "exception_with_another_label": case(EXCEPTION % "UserAgent_BadBots_HEADER", NEW, {ACL: "update"}),
    "rehearsal": case(CALL + 'mode = "count"', NEW, {ACL: "update"}),
    "all_logs": case(CALL + "logs = { all_requests = true }", NEW, {"aws_wafv2_web_acl_logging_configuration.this[0]": "update"}),
    "exception_of_no_rule": case(EXCEPTION % "SizeRestriction_BODY", refused="exceptions name rules that no group has"),
    "exception_of_a_rule_that_counts": case(EXCEPTION % "NewCVE_BODY", refused="does not block"),
    "exception_of_a_rule_that_challenges": case(EXCEPTION % "SignalNonBrowserUserAgent" + "managed_rule_groups = { bot_control = {} }", refused="does not block"),
}


# The type of the JSON of each type of the model. It is compared as it is: for isinstance, a boolean is an int.
JSON_TYPES = {"structure": dict, "list": list, "string": str, "blob": str, "boolean": bool, "integer": int, "long": int}


def check(value, shape, path):
    """What the model of the API says against a value."""
    found = SHAPES[shape]
    if type(value) is not JSON_TYPES[found["type"]]:
        return [f"{path} cannot be {value!r}"]
    if found["type"] == "structure":
        errors = [f"{path} has no {key}" for key in value if key not in found["members"]]
        errors += [f"{path} misses {key}" for key in found.get("required", []) if key not in value]
        return errors + [e for key, item in value.items() if key in found["members"] for e in check(item, found["members"][key]["shape"], f"{path}.{key}")]
    if found["type"] == "list":
        size = [] if found.get("min", 0) <= len(value) <= found.get("max", len(value)) else [f"{path} has {len(value)} items"]
        return size + [e for index, item in enumerate(value) for e in check(item, found["member"]["shape"], f"{path}[{index}]")]
    if found["type"] == "string" and ("enum" in found and value not in found["enum"] or "pattern" in found and not re.search(found["pattern"], value)):
        return [f"{path} cannot be {value!r}"]
    if found["type"] in ("integer", "long") and not found.get("min", value) <= value <= found.get("max", value):
        return [f"{path} cannot be {value}"]
    return []


def nesting(statement, path):
    """AWS also refuses an And or an Or with less than two statements, or right inside one of its own kind."""
    errors = []
    for kind, value in statement.items():
        inside = value["Statements"] if kind in ("AndStatement", "OrStatement") else [value[key] for key in ("Statement", "ScopeDownStatement") if key in value]
        if kind in ("AndStatement", "OrStatement") and (len(inside) < 2 or any(kind in item for item in inside)):
            errors.append(f"{path}: {kind} with one statement or right inside another")
        errors += [e for item in inside for e in nesting(item, path)]
    return errors


def problems(planned):
    # The rules are only known at the apply while a list of addresses is still to be created.
    rules = json.loads(planned[ACL].get("rule_json") or "[]")
    names, priorities = [item["Name"] for item in rules], [item["Priority"] for item in rules]
    repeated = [] if len(set(names)) == len(rules) == len(set(priorities)) else ["two rules have the same name or priority"]
    return repeated + check(rules, "Rules", "rules") + [e for item in rules for e in nesting(item["Statement"], item["Name"])]
