"""What the module does to a bucket that already exists, planned with the real provider by check:plans.

The simulated provider of the unit tests plans everything as new. When one of these cases turns red
after a new version of the provider, see whether the module still needs what it guards. The last ones
are about values that are only known at the apply, which a unit test cannot pass to the module.

The name of a case is the name of its bucket, so it has hyphens and no underscores.
"""

import json

ACCOUNT = "123456789012"
REGION = "ca-central-1"
KEY = f"arn:aws:kms:{REGION}:{ACCOUNT}:key/11111111-2222-3333-4444-555555555555"
ARN = "arn:aws:s3:::CASE"

BUCKET = "aws_s3_bucket.this"
PUBLIC_ACCESS = "aws_s3_bucket_public_access_block.this"
OWNERSHIP = "aws_s3_bucket_ownership_controls.this"
ENCRYPTION = "aws_s3_bucket_server_side_encryption_configuration.this"
VERSIONING = "aws_s3_bucket_versioning.this[0]"
LOCK = "aws_s3_bucket_object_lock_configuration.this[0]"
LIFECYCLE = "aws_s3_bucket_lifecycle_configuration.this[0]"
POLICY = "aws_s3_bucket_policy.this[0]"
NOTIFICATION = "aws_s3_bucket_notification.this[0]"
PERMISSION = 'aws_lambda_permission.notification["thumbnail"]'
# What a call with only the name creates.
ALL = (BUCKET, PUBLIC_ACCESS, OWNERSHIP, ENCRYPTION, VERSIONING, LIFECYCLE, POLICY)

NAME = 'name = "CASE"\n'
REQUIRE_TLS = {
    "Sid": "RequireTls",
    "Effect": "Deny",
    "Principal": "*",
    "Action": "s3:*",
    "Resource": [ARN, f"{ARN}/*"],
    "Condition": {"Bool": {"aws:SecureTransport": "false"}},
}


def condition(**given):
    """The filter of a rule with a single condition, or with none, as the provider reads it."""
    nothing = {"and": [], "object_size_greater_than": None, "object_size_less_than": None, "prefix": None, "tag": []}
    return nothing | (given or {"prefix": ""})


def conditions(**given):
    """The filter of a rule with two conditions or more, where what is not given is a zero."""
    nothing = {"object_size_greater_than": 0, "object_size_less_than": 0, "prefix": "", "tags": None}
    return condition(**{"and": [nothing | given]})


def rule(name, days=0, marker=False, noncurrent=0, abort=0, only=None, transitions=(), noncurrent_transitions=()):
    """A lifecycle rule as the provider reads it, for the whole bucket if it has no filter of its own."""
    return {
        "id": name,
        "status": "Enabled",
        "prefix": "",
        "filter": [only or condition()],
        "expiration": [{"date": None, "days": days, "expired_object_delete_marker": marker}] if days or marker else [],
        "noncurrent_version_expiration": (
            [{"newer_noncurrent_versions": None, "noncurrent_days": noncurrent}] if noncurrent else []
        ),
        "noncurrent_version_transition": [
            {"newer_noncurrent_versions": None, "noncurrent_days": days, "storage_class": storage_class}
            for storage_class, days in noncurrent_transitions
        ],
        "abort_incomplete_multipart_upload": [{"days_after_initiation": abort}] if abort else [],
        "transition": [
            {"date": None, "days": days, "storage_class": storage_class} for storage_class, days in transitions
        ],
    }


DEFAULTS = rule("defaults", marker=True, noncurrent=35, abort=7)


def bucket(key="", rules=(DEFAULTS,), locked=False):
    """The state of a bucket with the defaults of the module, as a refresh leaves it."""
    here = {"id": "CASE", "bucket": "CASE", "region": REGION}
    policy = json.dumps({"Version": "2012-10-17", "Statement": [REQUIRE_TLS]})
    encryption = {
        "apply_server_side_encryption_by_default": [
            {"kms_master_key_id": key, "sse_algorithm": "aws:kms" if key else "AES256"}
        ],
        "bucket_key_enabled": bool(key),
    }
    state = {
        BUCKET: here
        | {
            "acceleration_status": "",
            "acl": None,
            "arn": ARN,
            "bucket_domain_name": "CASE.s3.amazonaws.com",
            "bucket_namespace": "global",
            "bucket_prefix": "",
            "bucket_region": REGION,
            "bucket_regional_domain_name": f"CASE.s3.{REGION}.amazonaws.com",
            "cors_rule": [],
            "force_destroy": False,
            "grant": [],
            "hosted_zone_id": "Z1QDHH18159H29",
            "lifecycle_rule": [],
            "logging": [],
            "object_lock_configuration": [],
            "object_lock_enabled": locked,
            "policy": policy,
            "replication_configuration": [],
            "request_payer": "BucketOwner",
            "server_side_encryption_configuration": [{"rule": [encryption]}],
            "tags": {},
            "tags_all": {},
            "timeouts": None,
            "versioning": [{"enabled": True, "mfa_delete": False}],
            "website": [],
            "website_domain": None,
            "website_endpoint": None,
        },
        PUBLIC_ACCESS: here
        | {
            "block_public_acls": True,
            "block_public_policy": True,
            "ignore_public_acls": True,
            "restrict_public_buckets": True,
            "skip_destroy": True,
        },
        OWNERSHIP: here | {"rule": [{"object_ownership": "BucketOwnerEnforced"}]},
        ENCRYPTION: here
        | {"expected_bucket_owner": "", "rule": [encryption | {"blocked_encryption_types": ["SSE-C"]}]},
        VERSIONING: here
        | {
            "expected_bucket_owner": "",
            "mfa": None,
            "versioning_configuration": [{"mfa_delete": "Disabled", "status": "Enabled"}],
        },
        LIFECYCLE: here
        | {
            "schema_version": 1,
            "expected_bucket_owner": "",
            "rule": list(rules),
            "timeouts": None,
            "transition_default_minimum_object_size": "all_storage_classes_128K",
        },
        POLICY: here | {"policy": policy},
    }
    if locked:
        state[LOCK] = here | {
            "expected_bucket_owner": "",
            "object_lock_enabled": "Enabled",
            "rule": [{"default_retention": [{"mode": "GOVERNANCE", "days": 30, "years": 0}]}],
            "token": "",
            "sensitive_attributes": ["token"],
        }
    return state


# One rule for each form of the filter.
RULES = """
lifecycle_rules = {
  all     = { all_objects = true, noncurrent_versions = { transitions = { GLACIER_IR = 5 }, expire_after_days = 10 } }
  larger  = { larger_than_bytes = 1048576, transitions = { INTELLIGENT_TIERING = 0 } }
  mixed   = { prefix = "backups/", tags = { team = "photos" }, transitions = { GLACIER_IR = 0, DEEP_ARCHIVE = 180 } }
  prefix  = { prefix = "logs/", expire_after_days = 90 }
  sizes   = { larger_than_bytes = 10, smaller_than_bytes = 100, expire_after_days = 30 }
  smaller = { smaller_than_bytes = 1024, expire_after_days = 30 }
  tag     = { tags = { keep = "week" }, expire_after_days = 7 }
  tags    = { tags = { keep = "week", team = "photos" }, expire_after_days = 7 }
}
"""
RULES_OF_THE_BUCKET = (
    DEFAULTS,
    rule("all", noncurrent=10, noncurrent_transitions=[("GLACIER_IR", 5)]),
    rule("larger", only=condition(object_size_greater_than=1048576), transitions=[("INTELLIGENT_TIERING", 0)]),
    rule(
        "mixed",
        only=conditions(prefix="backups/", tags={"team": "photos"}),
        transitions=[("GLACIER_IR", 0), ("DEEP_ARCHIVE", 180)],
    ),
    rule("prefix", days=90, only=condition(prefix="logs/")),
    rule("sizes", days=30, only=conditions(object_size_greater_than=10, object_size_less_than=100)),
    rule("smaller", days=30, only=condition(object_size_less_than=1024)),
    rule("tag", days=7, only=condition(tag=[{"key": "keep", "value": "week"}])),
    rule("tags", days=7, only=conditions(tags={"keep": "week", "team": "photos"})),
)


FUNCTION = f"arn:aws:lambda:{REGION}:{ACCOUNT}:function:thumbnail"
QUEUE = f"arn:aws:sqs:{REGION}:{ACCOUNT}:jobs"
TOPIC = f"arn:aws:sns:{REGION}:{ACCOUNT}:reports"
NOTIFICATIONS = f"""
eventbridge = true
notifications = {{
  thumbnail = {{ prefix = "images/", lambda = {{ arn = "{FUNCTION}:live" }} }}
  import    = {{ prefix = "imports/", suffix = ".csv", queue = {{ arn = "{QUEUE}" }} }}
  removal   = {{ events = ["s3:ObjectRemoved:*"], queue = {{ arn = "{QUEUE}" }} }}
  report    = {{ prefix = "reports/", topic = {{ arn = "{TOPIC}" }} }}
}}
"""


def notified():
    """The state of a bucket with those notifications."""

    def notification(name, prefix="", suffix="", events=("s3:ObjectCreated:*",), **destination):
        return {"id": name, "events": list(events), "filter_prefix": prefix, "filter_suffix": suffix} | destination

    return bucket() | {
        NOTIFICATION: {
            "id": "CASE",
            "bucket": "CASE",
            "region": REGION,
            "eventbridge": True,
            "lambda_function": [notification("thumbnail", "images/", lambda_function_arn=f"{FUNCTION}:live")],
            "queue": [
                notification("import", "imports/", ".csv", queue_arn=QUEUE),
                notification("removal", events=["s3:ObjectRemoved:*"], queue_arn=QUEUE),
            ],
            "topic": [notification("report", "reports/", topic_arn=TOPIC)],
        },
        # The provider reads the function and the alias apart, even when they were written in one piece.
        PERMISSION: {
            "id": "CASE-thumbnail",
            "statement_id": "CASE-thumbnail",
            "statement_id_prefix": "",
            "region": REGION,
            "action": "lambda:InvokeFunction",
            "event_source_token": None,
            "function_name": FUNCTION,
            "function_url_auth_type": None,
            "invoked_via_function_url": None,
            "principal": "s3.amazonaws.com",
            "principal_org_id": None,
            "qualifier": "live",
            "source_account": ACCOUNT,
            "source_arn": ARN,
        },
    }


def rules(**given):
    """The argument lifecycle_rules, with a rule whose prefix is only known at the apply, beside the ones
    given in HCL."""
    unknown = '{ prefix = "${module.CASE.bucket_regional_domain_name}/", tags = { a = "b" }, expire_after_days = 1 }'
    body = "\n".join(f"{key} = {value}" for key, value in ({"a_unknown": unknown} | given).items())
    return f"lifecycle_rules = {{\n{body}\n}}"


def notifications(**given):
    """The argument notifications, with a function and a queue whose ARN is only known at the apply, beside
    the ones given in HCL."""
    unknown = "{ arn = module.CASE.bucket_regional_domain_name }"
    ours = {
        "thumbnail": f'{{ prefix = "images/", lambda = {unknown} }}',
        "a_import": f'{{ prefix = "imports/", queue = {unknown} }}',
    }
    body = "\n".join(f"{key} = {value}" for key, value in (ours | given).items())
    return f"notifications = {{\n{body}\n}}"


def documents(**given):
    """The argument access_policies, with a document that cites the domain of the bucket, which nothing
    tells before the apply, beside the ones given in HCL."""
    unknown = 'jsonencode({ Statement = [{ Sid = "Unknown", Resource = module.CASE.bucket_regional_domain_name }] })'
    body = "\n".join(f"{key} = {value}" for key, value in ({"a_unknown": f"{{ json = {unknown} }}"} | given).items())
    return f"access_policies = {{\n{body}\n}}"


CASES = {
    "unchanged": case(NAME, bucket()),
    "own-key-unchanged": case(NAME + f'encryption = {{ kms_key_arn = "{KEY}" }}', bucket(key=KEY)),
    "own-key-to-sse-s3": case(NAME, bucket(key=KEY), {ENCRYPTION: "update"}),
    # The provider plans nothing when the argument is left out, so the module always writes it.
    "bucket-key-turned-off": case(
        NAME + f'encryption = {{ kms_key_arn = "{KEY}", bucket_key = false }}', bucket(key=KEY), {ENCRYPTION: "update"}
    ),
    # The rule that deletes the old versions stays: turning versioning off deletes none of them.
    "versioning-turned-off": case(NAME + "versioning = { enabled = false }", bucket(), {VERSIONING: "delete"}),
    # AWS does not turn a lock off. Without object_lock only the default period goes, and the bucket stays.
    "lock-unchanged": case(NAME + "object_lock = { days = 30 }", bucket(locked=True)),
    "lock-no-longer-asked-for": case(NAME, bucket(locked=True), {LOCK: "delete"}),
    "lock-turned-on-later": case(NAME + "object_lock = { days = 30 }", bucket(), {LOCK: "create"}),
    "every-form-of-filter-unchanged": case(NAME + RULES, bucket(rules=RULES_OF_THE_BUCKET)),
    "notifications-unchanged": case(NAME + NOTIFICATIONS, notified()),
    # A function and a queue created in the same apply as the bucket.
    "destinations-known-only-at-the-apply": case(
        NAME + notifications(),
        changes=dict.fromkeys((*ALL, NOTIFICATION, PERMISSION), "create"),
    ),
    "prefix-known-only-at-the-apply": case(NAME + rules(), changes=dict.fromkeys(ALL, "create")),
    "document-known-only-at-the-apply": case(NAME + documents(), changes=dict.fromkeys(ALL, "create")),
    # The document that is not known yet does not hide the mistakes of the others. Their mistakes come
    # from the name of the bucket, which validate does not know: one that it already sees would stop it
    # before the plan of the other refused cases.
    "repeated-sid-beside-a-document-known-only-at-the-apply": case(
        NAME
        + documents(
            one='{ json = jsonencode({ Statement = [{ Sid = module.CASE.name }] }) }',
            two='{ json = jsonencode({ Statement = [{ Sid = module.CASE.name }] }) }',
        ),
        refused="must not repeat a Sid",
    ),
    "wrong-notification-beside-destinations-known-only-at-the-apply": case(
        NAME + notifications(other='{ prefix = "in/", queue = { arn = module.CASE.name } }'),
        refused="queue.arn, the one of an SQS queue",
    ),
    "overlap-of-destinations-known-only-at-the-apply": case(
        NAME
        + notifications(
            one=f'{{ prefix = module.CASE.name, queue = {{ arn = "{QUEUE}" }} }}',
            two=f'{{ prefix = module.CASE.name, topic = {{ arn = "{TOPIC}" }} }}',
        ),
        refused="must not have two entries that take the same event",
    ),
    "wrong-rule-beside-a-prefix-known-only-at-the-apply": case(
        NAME + rules(other='{ prefix = "a/", expire_after_days = length(module.CASE.name) - 100 }'),
        refused="must be whole numbers of days, from 1",
    ),
    "wrong-document-beside-one-known-only-at-the-apply": case(
        NAME + documents(other="{ json = jsonencode({ Statements = module.CASE.name }) }"),
        refused="must be a policy document in JSON",
    ),
    # Nor does an origin, such as the domain of a new distribution, hide the mistake of another rule.
    "wrong-origin-beside-one-known-only-at-the-apply": case(
        NAME
        + """cors_rules = {
          a_new = { allowed_origins = ["https://${module.CASE.bucket_regional_domain_name}"], allowed_methods = ["GET"] }
          wrong = { allowed_origins = ["https://${module.CASE.name}/"], allowed_methods = ["GET"] }
        }""",
        refused="without a slash at the end",
    ),
    # Nor does the ARN of a new bucket.
    "wrong-copy-beside-one-known-only-at-the-apply": case(
        NAME
        + """replication = {
          role_arn = "arn:aws:iam::123456789012:role/replication"
          rules = {
            a_new = { bucket_arn = module.CASE.arn }
            wrong = { bucket_arn = module.CASE.name }
          }
        }""",
        refused="must be the ARN of a bucket",
    ),
}
