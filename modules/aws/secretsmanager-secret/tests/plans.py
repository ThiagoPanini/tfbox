"""What the module does to a secret that already exists, planned with the real provider by check:plans.

The promise of most cases is what they leave alone: a value that nobody asked to change is not written
again, and the one that was written outside is never touched.
"""

import hashlib

ARN = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:CASE-AbCdEf"
FUNCTION = "arn:aws:lambda:ca-central-1:123456789012:function:rotation"

SECRET = "aws_secretsmanager_secret.this"
INITIAL = "aws_secretsmanager_secret_version.initial[0]"
ROTATION = "aws_secretsmanager_secret_rotation.this[0]"
PERMISSION = "aws_lambda_permission.rotation[0]"

# The numbers that the module gives to these keys, as tests/unit.tftest.hcl has them.
DRAWN, DRAWN_AGAIN, GIVEN = 54777799, 147992516, 154051762


def answer(operation, request, resources):
    """The provider asks for the labels of a secret with keys that are given."""
    if operation != "ListSecretVersionIds":
        return None
    versions = [
        {"VersionId": found["version_id"], "VersionStages": found["version_stages"]}
        for resource in resources
        if resource["type"] == "aws_secretsmanager_secret_version"
        for found in (instance["attributes"] for instance in resource["instances"])
        if found["secret_id"] == request["SecretId"]
    ]
    return {"ARN": request["SecretId"], "Name": "CASE", "Versions": versions}


def key(name):
    return f'aws_secretsmanager_secret_version.key["{name}"]'


def version(token, number, *labels):
    return {
        "id": f"{ARN}|{token}",
        "arn": ARN,
        "secret_arn": ARN,
        "secret_id": ARN,
        "region": "ca-central-1",
        "secret_string": "",
        "secret_binary": "",
        "secret_string_wo": None,
        "secret_string_wo_version": number,
        "has_secret_string_wo": True,
        "version_id": token,
        "version_stages": list(labels),
        "sensitive_attributes": ["secret_string", "secret_binary", "secret_string_wo"],
    }


def secret(*initial, written=(), **changed):
    """A secret as the module creates it, with the labels of its first version and the number of each key."""
    found = {
        SECRET: {
            "id": ARN,
            "arn": ARN,
            "name": "CASE",
            "name_prefix": "",
            "description": "",
            "force_overwrite_replica_secret": False,
            "kms_key_id": "",
            "policy": "",
            "recovery_window_in_days": 30,
            "region": "ca-central-1",
            "replica": [],
            "tags": {},
            "tags_all": {},
            "type": "",
            **changed,
        }
    }
    if initial:
        found[INITIAL] = version("00000000-0000-0000-0000-000000000000", 1, *initial)
    for position, (name, number) in enumerate(dict(written).items(), 1):
        found[key(name)] = version(f"{position:08d}-0000-0000-0000-000000000000", number, f"{name}-{number}")
    return found


# After something was written outside, AWS takes the current label from the first version.
FILLED = ("AWSPREVIOUS", "initial")


def call(*lines, **keys):
    return "\n".join(('name = "CASE"', "keys = {", *(f"{name} = {source}" for name, source in keys.items()), "}", *lines))


def rotated(name, alias):
    """The rotation of a secret by an alias of its function, with the permission as AWS gives it back."""
    statement = f"{name}-{hashlib.sha256(name.encode()).hexdigest()[:8]}-rotation"
    return {
        ROTATION: {
            "id": ARN,
            "region": "ca-central-1",
            "secret_id": ARN,
            "rotation_enabled": True,
            "rotation_lambda_arn": f"{FUNCTION}:{alias}",
            "rotate_immediately": False,
            "external_secret_rotation_metadata": [],
            "external_secret_rotation_role_arn": "",
            "rotation_rules": [{"automatically_after_days": 0, "duration": "", "schedule_expression": "rate(30 days)"}],
        },
        PERMISSION: {
            "id": statement,
            "statement_id": statement,
            "statement_id_prefix": "",
            "region": "ca-central-1",
            "function_name": FUNCTION,
            "qualifier": alias,
            "action": "lambda:InvokeFunction",
            "principal": "secretsmanager.amazonaws.com",
            "source_arn": ARN,
            "source_account": None,
            "event_source_token": None,
            "function_url_auth_type": None,
            "invoked_via_function_url": None,
            "principal_org_id": None,
        },
    }


CASES = {
    # --- what does not change ---
    "unchanged": case(
        call(SESSION_SECRET="{ generated = {} }", EMAIL_API_KEY="{}"),
        secret("AWSCURRENT", "initial", written={"SESSION_SECRET": DRAWN}),
    ),
    "written_outside": case(
        call(SESSION_SECRET="{ generated = {} }", EMAIL_API_KEY="{}"),
        secret(*FILLED, written={"SESSION_SECRET": DRAWN}),
    ),
    "value_not_needed": case(call(ACCESS_KEY="{ given = {} }"), secret(*FILLED, written={"ACCESS_KEY": GIVEN})),
    "value_without_a_new_version": case(
        call('values = { ACCESS_KEY = "another-value" }', ACCESS_KEY="{ given = {} }"),
        secret(*FILLED, written={"ACCESS_KEY": GIVEN}),
    ),
    "another_key_from_outside": case(
        call(SESSION_SECRET="{ generated = {} }", EMAIL_API_KEY="{}", MAPS_API_KEY="{}"),
        secret(*FILLED, written={"SESSION_SECRET": DRAWN}),
    ),
    # --- one key at a time ---
    "drawn_again": case(
        call(SESSION_SECRET="{ generated = { version = 2 } }", SIGNING_KEY="{ generated = {} }", EMAIL_API_KEY="{}"),
        secret(*FILLED, written={"SESSION_SECRET": DRAWN, "SIGNING_KEY": DRAWN}),
        {key("SESSION_SECRET"): "create_then_delete"},
    ),
    "given_again": case(
        call('values = { ACCESS_KEY = "another-value" }', ACCESS_KEY="{ given = { version = 2 } }"),
        secret(*FILLED, written={"ACCESS_KEY": GIVEN}),
        {key("ACCESS_KEY"): "create_then_delete"},
    ),
    "one_more": case(
        call(SESSION_SECRET="{ generated = {} }", SIGNING_KEY="{ generated = {} }"),
        secret(*FILLED, written={"SESSION_SECRET": DRAWN}),
        {key("SIGNING_KEY"): "create"},
    ),
    "one_less": case(
        call(SESSION_SECRET="{ generated = {} }"),
        secret(*FILLED, written={"SESSION_SECRET": DRAWN, "SIGNING_KEY": DRAWN}),
        {key("SIGNING_KEY"): "delete"},
    ),
    "from_now_on_outside": case(
        call(SESSION_SECRET="{}"),
        secret(*FILLED, written={"SESSION_SECRET": DRAWN}),
        {key("SESSION_SECRET"): "delete"},
    ),
    # Without its label, AWS may delete the version. The label comes back, and the value is not written again.
    "label_taken_away": case(
        call(SESSION_SECRET="{ generated = {} }"),
        secret(*FILLED, written={"SESSION_SECRET": DRAWN})
        | {key("SESSION_SECRET"): version("00000001-0000-0000-0000-000000000000", DRAWN)},
        {key("SESSION_SECRET"): "update"},
    ),
    # --- a value that is missing ---
    "new_version_without_the_value": case(
        call(ACCESS_KEY="{ given = { version = 2 } }"),
        secret(*FILLED, written={"ACCESS_KEY": GIVEN}),
        refused="The value of ACCESS_KEY has to be written",
    ),
    "missing_value_and_other_changes": case(
        call('tags = { team = "orders" }', ACCESS_KEY="{ given = { version = 2 } }"),
        secret(*FILLED, written={"ACCESS_KEY": GIVEN}),
        refused="The value of ACCESS_KEY has to be written",
    ),
    "other_changes_only": case(
        call('tags = { team = "orders" }', ACCESS_KEY="{ given = {} }"),
        secret(*FILLED, written={"ACCESS_KEY": GIVEN}),
        {SECRET: "update"},
    ),
    # --- a secret that already existed, which was imported ---
    "keys_of_an_imported_secret": case(
        call(SESSION_SECRET="{ generated = {} }", EMAIL_API_KEY="{}"),
        secret(),
        {INITIAL: "create", key("SESSION_SECRET"): "create"},
    ),
    # Without any version, the provider has no list of them, and not an empty one.
    "given_key_of_an_imported_secret": case(
        call('values = { ACCESS_KEY = "example-value" }', ACCESS_KEY="{ given = {} }"),
        secret(),
        {INITIAL: "create", key("ACCESS_KEY"): "create"},
    ),
    "missing_value_of_an_imported_secret": case(
        call(ACCESS_KEY="{ given = {} }"), secret(), refused="The value of ACCESS_KEY has to be written"
    ),
    # --- the rotation ---
    "rotation_by_an_alias": case(
        call(f'rotation = {{ lambda = {{ arn = "{FUNCTION}:live" }} }}', EMAIL_API_KEY="{}"),
        secret(*FILLED) | rotated("rotation_by_an_alias", "live"),
    ),
    "another_schedule": case(
        call(f'rotation = {{ lambda = {{ arn = "{FUNCTION}:live" }}, schedule_expression = "rate(7 days)" }}', EMAIL_API_KEY="{}"),
        secret(*FILLED) | rotated("another_schedule", "live"),
        {ROTATION: "update"},
    ),
    "another_alias": case(
        call(f'rotation = {{ lambda = {{ arn = "{FUNCTION}:next" }} }}', EMAIL_API_KEY="{}"),
        secret(*FILLED) | rotated("another_alias", "live"),
        {ROTATION: "update", PERMISSION: "replace"},
    ),
    # --- the secret itself ---
    "renamed": case(
        call(SESSION_SECRET="{ generated = {} }").replace('name = "CASE"', 'name = "other"'),
        secret(*FILLED, written={"SESSION_SECRET": DRAWN}),
        dict.fromkeys((SECRET, INITIAL, key("SESSION_SECRET")), "create_then_delete"),
    ),
    "another_encryption_key": case(
        call('encryption = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-2222-3333-4444-555555555555" }'),
        secret(),
        {SECRET: "update"},
    ),
    # AWS keeps the key and gives it back, so every plan shows the removal again.
    "the_alias_of_the_aws_key_removed": case(
        call(), secret(kms_key_id="alias/aws/secretsmanager"), {SECRET: "update"}
    ),
    "one_replica_less": case(
        call("replicas = { us-east-2 = {} }"),
        secret(
            replica=[
                {"region": region, "kms_key_id": "alias/aws/secretsmanager", "status": "InSync", "status_message": "", "last_accessed_date": ""}
                for region in ("us-east-2", "us-west-2")
            ]
        ),
        {SECRET: "update"},
    ),
}
