"""What the module does to a table that already exists, planned with the real provider by check:plans.

Most of these cases guard something that the provider plans wrong or does not plan at all. When one
turns red after a new version of the provider, see whether the module still needs its way around it.
"""

import json

ACCOUNT = "123456789012"
KEY = f"arn:aws:kms:ca-central-1:{ACCOUNT}:key/11111111-2222-3333-4444-555555555555"
OTHER_KEY = f"arn:aws:kms:ca-central-1:{ACCOUNT}:key/99999999-2222-3333-4444-555555555555"
ARN = f"arn:aws:dynamodb:ca-central-1:{ACCOUNT}:table/CASE"
WARM = [{"read_units_per_second": 12000, "write_units_per_second": 4000}]

TABLE = "aws_dynamodb_table.this"
UPDATED = {TABLE: "update"}


def answer(operation, request, resources):
    """The provider asks for the keys of the indexes even without a refresh."""
    if operation != "DescribeTable":
        return None
    tables = [resource["instances"][0]["attributes"] for resource in resources if resource["type"] == "aws_dynamodb_table"]
    for table in tables:
        if table["name"] == request["TableName"]:
            indexes = [
                {
                    "IndexName": index["name"],
                    "KeySchema": [
                        {"AttributeName": key["attribute_name"], "KeyType": key["key_type"]} for key in index["key_schema"]
                    ],
                }
                for index in table["global_secondary_index"]
            ]
            return {"Table": {"TableName": table["name"], "TableStatus": "ACTIVE", "GlobalSecondaryIndexes": indexes}}
    return None


def limits(read=0, write=0):
    """AWS returns nothing for a side without a limit, which the provider writes as 0."""
    return [{"max_read_request_units": read, "max_write_request_units": write}]


def index(name, partition, sort=(), projection="ALL", non_key=(), capacity=0, throughput=()):
    keys = [{"attribute_name": key, "key_type": "HASH"} for key in partition]
    keys += [{"attribute_name": key, "key_type": "RANGE"} for key in sort]
    return {
        "name": name,
        "hash_key": partition[0] if len(partition) == 1 else "",
        "range_key": sort[0] if len(sort) == 1 else "",
        "key_schema": keys,
        "projection_type": projection,
        "non_key_attributes": list(non_key),
        "read_capacity": capacity,
        "write_capacity": capacity,
        "on_demand_throughput": list(throughput),
        "warm_throughput": WARM,
    }


def table(*indexes, numbers=(), **changed):
    """A table with the defaults of the module. The keys of its indexes are strings, except for the numbers."""
    names = dict.fromkeys(key["attribute_name"] for found in indexes for key in found["key_schema"])
    attributes = [{"name": name, "type": "N" if name in numbers else "S"} for name in ("id", *names)]
    return {
        "schema_version": 1,
        "id": "CASE",
        "name": "CASE",
        "arn": ARN,
        "attribute": attributes,
        "billing_mode": "PAY_PER_REQUEST",
        "deletion_protection_enabled": True,
        "global_secondary_index": list(indexes),
        "global_table_witness": [],
        "hash_key": "id",
        "import_table": [],
        "local_secondary_index": [],
        "on_demand_throughput": [],
        "point_in_time_recovery": [{"enabled": True, "recovery_period_in_days": 35}],
        "range_key": None,
        "read_capacity": 0,
        "region": "ca-central-1",
        "replica": [],
        "server_side_encryption": [],
        "stream_arn": "",
        "stream_enabled": False,
        "stream_label": "",
        "stream_view_type": "",
        "table_class": "STANDARD",
        "tags": {},
        "tags_all": {},
        "ttl": [{"attribute_name": "", "enabled": False}],
        "warm_throughput": WARM,
        "write_capacity": 0,
        **changed,
    }


def encrypted(key=""):
    """Without a key, the one managed by AWS, as the provider writes it."""
    return table(server_side_encryption=[{"enabled": True, "kms_key_arn": key}])


def call(*lines):
    return "\n".join(('name = "CASE"', 'partition_key = { name = "id" }', *lines))


def indexed(**indexes):
    """The indexes of a call, by name, each one with its partition key or with its whole body."""
    bodies = (f"{name} = {{ {body if '=' in body else by(body)} }}" for name, body in indexes.items())
    return "global_secondary_indexes = {\n" + "\n".join(bodies) + "\n}"


def by(key):
    return f'partition_keys = [{{ name = "{key}" }}]'


# --- upgrade from 1.0.0 ---

FORMER = table(
    deletion_protection_enabled=False, point_in_time_recovery=[{"enabled": False, "recovery_period_in_days": 0}]
)

CASES = {
    "upgraded": case(call(), {TABLE: FORMER}, UPDATED),
    "upgraded_without_protection": case(
        call("deletion_protection = false", "point_in_time_recovery = { enabled = false }"), {TABLE: FORMER}
    ),
    "unchanged": case(call(), {TABLE: table()}),
}

# --- indexes ---

EMAIL, STATUS = index("email", ["email"]), index("status", ["status"])
PLACE = index("place", ["country", "city"], ["status", "age"], "INCLUDE", ["currency", "total"])
CAPACITY = "provisioned_capacity = { read_units = 5, write_units = 5 }"
PROVISIONED = {"billing_mode": "PROVISIONED", "read_capacity": 5, "write_capacity": 5}

CASES |= {
    "index_unchanged": case(call(indexed(email="email")), {TABLE: table(EMAIL)}),
    "index_of_several_attributes_unchanged": case(
        call(
            indexed(
                place="""
                  partition_keys     = [{ name = "country" }, { name = "city" }]
                  sort_keys          = [{ name = "status" }, { name = "age", type = "N" }]
                  projection_type    = "INCLUDE"
                  non_key_attributes = ["total", "currency"]
                """
            )
        ),
        {TABLE: table(PLACE, numbers=["age"])},
    ),
    "index_provisioned_unchanged": case(
        call(CAPACITY, indexed(email=f"{by('email')}\n provisioned_capacity = {{ read_units = 5, write_units = 5 }}")),
        {TABLE: table(index("email", ["email"], capacity=5), **PROVISIONED)},
    ),
    "one_of_two_indexes_removed": case(call(indexed(email="email")), {TABLE: table(EMAIL, STATUS)}, UPDATED),
    # The provider plans no change, and the index would stay in AWS, charged.
    "last_index_removed": case(call(), {TABLE: table(EMAIL)}, refused="AWS keeps"),
    "last_two_indexes_removed": case(call(), {TABLE: table(EMAIL, STATUS)}, refused="AWS keeps"),
    "last_provisioned_index_removed": case(
        call(CAPACITY), {TABLE: table(index("email", ["email"], capacity=5), **PROVISIONED)}, refused="AWS keeps"
    ),
}

# --- cost ---

READ_LIMIT = "on_demand_limits = { read_units = 5 }"

CASES |= {
    "limit_of_one_side_unchanged": case(call(READ_LIMIT), {TABLE: table(on_demand_throughput=limits(read=5))}),
    "limits_unchanged": case(
        call("on_demand_limits = { read_units = 5, write_units = 7 }"),
        {TABLE: table(on_demand_throughput=limits(read=5, write=7))},
    ),
    "limit_lifted": case(
        call("on_demand_limits = { read_units = -1 }"), {TABLE: table(on_demand_throughput=limits(read=5))}, UPDATED
    ),
    "limit_inherited_by_an_index_unchanged": case(
        call(READ_LIMIT, indexed(email="email")),
        {TABLE: table(index("email", ["email"], throughput=limits(read=5)), on_demand_throughput=limits(read=5))},
    ),
    "limit_of_an_index_unchanged": case(
        call(indexed(email=f"{by('email')}\n on_demand_limits = {{ write_units = 7 }}")),
        {TABLE: table(index("email", ["email"], throughput=limits(write=7)))},
    ),
    "limit_of_an_index_lifted": case(
        call(indexed(email=f"{by('email')}\n on_demand_limits = {{ read_units = -1 }}")),
        {TABLE: table(index("email", ["email"], throughput=limits(read=5)))},
        UPDATED,
    ),
    "ttl_unchanged": case(
        call('ttl = { attribute_name = "expires_at" }'),
        {TABLE: table(ttl=[{"attribute_name": "expires_at", "enabled": True}])},
    ),
    "ttl_turned_off": case(
        call('ttl = { attribute_name = "expires_at", enabled = false }'),
        {TABLE: table(ttl=[{"attribute_name": "expires_at", "enabled": True}])},
        UPDATED,
    ),
    "ttl_that_stays_off": case(call('ttl = { attribute_name = "expires_at", enabled = false }'), {TABLE: table()}),
}

# --- access ---

OWN_KEY, AWS_KEY = f'encryption = {{ kms_key_arn = "{KEY}" }}', "encryption = {}"
POLICY = json.dumps(
    {
        "Version": "2012-10-17",
        "Statement": [{"Effect": "Deny", "Principal": "*", "Action": "dynamodb:Scan", "Resource": ARN}],
    }
)

CASES |= {
    "own_key_unchanged": case(call(OWN_KEY), {TABLE: encrypted(KEY)}),
    "own_key_changed": case(call(OWN_KEY), {TABLE: encrypted(OTHER_KEY)}, UPDATED),
    "own_key_to_none": case(call(), {TABLE: encrypted(KEY)}, UPDATED),
    # The provider plans no change, and the table would stay on the former key.
    "own_key_to_the_one_of_aws": case(call(AWS_KEY), {TABLE: encrypted(KEY)}, refused="does not move the table"),
    "key_of_aws_unchanged": case(call(AWS_KEY), {TABLE: encrypted()}),
    "key_of_aws_to_none": case(call(), {TABLE: encrypted()}, UPDATED),
    "none_to_the_key_of_aws": case(call(AWS_KEY), {TABLE: table()}, UPDATED),
    "policy_unchanged": case(
        call(f"access_policy = {{ json = {json.dumps(POLICY)} }}"),
        {
            TABLE: table(),
            "aws_dynamodb_resource_policy.this[0]": {
                "id": ARN,
                "resource_arn": ARN,
                "policy": POLICY,
                "revision_id": "1",
                "confirm_remove_self_resource_access": False,
                "region": "ca-central-1",
            },
        },
    ),
}

# --- contributor insights ---

THROTTLED, BOTH = "THROTTLED_KEYS", "ACCESSED_AND_THROTTLED_KEYS"
ON, ON_FOR_BOTH = "contributor_insights = {}", f'contributor_insights = {{ mode = "{BOTH}" }}'
KEYS = ["list", ["object", {"name": "string", "type": "string"}]]
INDEX = {"partition_keys": KEYS, "sort_keys": KEYS, "projection_type": "string", "non_key_attributes": ["set", "string"]}


def stored(value, kind):
    typed = {"value": value, "type": kind}
    return {"id": "x", "input": typed, "output": typed, "triggers_replace": None}


def diagnosed(existing, *names, mode=THROTTLED):
    """The state of a table with the diagnosis on, and of its indexes, each one named after its key."""

    def insights(name):
        return {
            "id": f"name:CASE/index:{name}/{ACCOUNT}",
            "table_name": "CASE",
            "index_name": name,
            "mode": mode,
            "region": "ca-central-1",
        }

    state = {
        TABLE: existing,
        "terraform_data.insights_mode[0]": stored(mode, "string"),
        "aws_dynamodb_contributor_insights.table[0]": insights(""),
    }
    for name in names:
        keys = {"partition_keys": [{"name": name, "type": "S"}], "sort_keys": []}
        definition = {**keys, "projection_type": "ALL", "non_key_attributes": []}
        state[f'terraform_data.insights_index["{name}"]'] = stored(definition, ["object", INDEX])
        state[f'aws_dynamodb_contributor_insights.index["{name}"]'] = insights(name)
    return state


def diagnosis(action, *names):
    """The same action on the diagnosis of the table, given as "", and of indexes."""
    addresses = (f'index["{name}"]' if name else "table[0]" for name in names)
    return {f"aws_dynamodb_contributor_insights.{address}": action for address in addresses}


INDEXED = indexed(email="email", status="status")
SORTED = by("email") + '\n sort_keys = [{ name = "status" }]'

CASES |= {
    "diagnosis_unchanged": case(call(ON, INDEXED), diagnosed(table(EMAIL, STATUS), "email", "status")),
    # The provider plans an update, which then fails.
    "diagnosis_with_another_mode": case(
        call(ON_FOR_BOTH, INDEXED),
        diagnosed(table(EMAIL, STATUS), "email", "status"),
        {"terraform_data.insights_mode[0]": "update", **diagnosis("replace", "", "email", "status")},
    ),
    "diagnosis_with_one_more_index": case(
        call(ON, INDEXED),
        diagnosed(table(EMAIL), "email"),
        {**UPDATED, 'terraform_data.insights_index["status"]': "create", **diagnosis("create", "status")},
    ),
    # AWS deletes the rules of what it recreates, and the provider plans nothing for them.
    "diagnosis_of_a_recreated_index": case(
        call(ON, indexed(email=SORTED, status="status")),
        diagnosed(table(EMAIL, STATUS), "email", "status"),
        {**UPDATED, 'terraform_data.insights_index["email"]': "update", **diagnosis("replace", "email")},
    ),
    "diagnosis_of_a_recreated_table": case(
        call(ON, indexed(email="email"), 'sort_key = { name = "age", type = "N" }'),
        diagnosed(table(EMAIL), "email"),
        {TABLE: "replace", **diagnosis("replace", "", "email")},
    ),
    "diagnosis_of_an_updated_table": case(
        call(ON, indexed(email="email"), "point_in_time_recovery = { recovery_period_in_days = 7 }"),
        diagnosed(table(EMAIL), "email"),
        UPDATED,
    ),
}
