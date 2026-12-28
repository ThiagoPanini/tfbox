"""What the module does to a database that already exists, planned with the real provider by check:plans.

Most of these cases guard something that the provider plans wrong: it would recreate the database, or take
a version or a label of the secret back. When one turns red after a new version of the provider, see whether
the module still needs its way around it.
"""

import hashlib
import json

ACCOUNT = "123456789012"
DB = "aws_db_instance.this"
TEMPLATE = "postgres://{username}:{password}@{host}:{port}/{database}"
# Without the name of the case, because it is part of a hash.
HOST = "orders.abcdefgh.ca-central-1.rds.amazonaws.com"
SECRET = f"arn:aws:secretsmanager:ca-central-1:{ACCOUNT}:secret:CASE-credentials-AbCdEf"

def number(text):
    """The number that the module derives from a text, as in parseint(substr(sha1(text), 0, 7), 16)."""
    return int(hashlib.sha1(text.encode()).hexdigest()[:7], 16)


def compact(value):
    """A value as jsonencode writes it."""
    return json.dumps(value, separators=(",", ":"), sort_keys=True)


def answer(operation, request, resources):
    """Who reads the stored password during the plan is the ephemeral resource."""
    if operation == "GetSecretValue":
        return {"ARN": request["SecretId"], "Name": "x", "VersionId": request["VersionId"], "SecretString": "stored-password", "VersionStages": ["password-1"]}
    return None


def call(**changes):
    """A call of the module: PostgreSQL with one connection string, and what the case changes."""
    arguments = {
        "name": '"CASE"', "engine": '"postgres"', "engine_version": '"17"', "instance_class": '"db.t4g.micro"', "storage": "{ size = 20 }", "database_name": '"orders"',
        "subnet_ids": '["subnet-1", "subnet-2"]', "security_group_ids": '["sg-1"]', "connection_strings": f'{{ api = "{TEMPLATE}" }}',
    } | changes
    return "\n".join(f"  {key} = {value}" for key, value in arguments.items() if value is not None)


def secret_state(name="CASE", version="password-version", username="dbadmin", database="orders", port=5432, product="postgres", label="password-1", templates={"api": TEMPLATE}):
    secret = SECRET.replace("CASE", name)
    def held(identifier, wo, stages):
        return {"id": f"{secret}|{identifier}", "arn": secret, "secret_arn": secret, "secret_id": secret, "version_id": identifier, "version_stages": stages, "has_secret_string_wo": True, "secret_string_wo_version": wo, "region": "ca-central-1", "secret_string": "", "secret_binary": "", "sensitive_attributes": ["secret_string", "secret_binary", "secret_string_wo"]}
    return {
        "aws_secretsmanager_secret.this[0]": {"id": secret, "arn": secret, "name": f"{name}-credentials", "name_prefix": "", "description": f"Master user and connection strings of the RDS instance {name}", "recovery_window_in_days": 0, "force_overwrite_replica_secret": False, "kms_key_id": "", "policy": "", "replica": [], "tags": {}, "tags_all": {}, "region": "ca-central-1"},
        "aws_secretsmanager_secret_version.initial[0]": held("initial-version", 1, ["initial", "AWSPREVIOUS"]),
        "aws_secretsmanager_secret_version.password[0]": held(version, 1, [label]),
        "aws_secretsmanager_secret_version.connection[0]": held("connection-version", number(compact([templates, product, HOST.replace("CASE", name), port, username, database, version])), ["AWSCURRENT"]),
    }


def state(name="CASE", **instance):
    """A database that the module created, with its groups and log groups."""
    base = {
        "schema_version": 2, "id": "db-ABCDEFGH", "resource_id": "db-ABCDEFGH", "identifier": name, "identifier_prefix": "", "arn": f"arn:aws:rds:ca-central-1:{ACCOUNT}:db:{name}", "region": "ca-central-1",
        "address": HOST.replace("CASE", name), "endpoint": HOST.replace("CASE", name) + ":5432", "hosted_zone_id": "Z1", "status": "available", "engine": "postgres", "engine_version": "17", "engine_version_actual": "17.6",
        "engine_lifecycle_support": "open-source-rds-extended-support-disabled", "instance_class": "db.t4g.micro", "allocated_storage": 20, "max_allocated_storage": 40, "storage_type": "gp3", "iops": 3000, "storage_throughput": 125,
        "storage_encrypted": True, "kms_key_id": f"arn:aws:kms:ca-central-1:{ACCOUNT}:key/1", "db_name": "orders", "username": "dbadmin", "password_wo_version": number("password-version"), "port": 5432,
        "db_subnet_group_name": name, "vpc_security_group_ids": ["sg-1"], "publicly_accessible": False, "multi_az": False, "availability_zone": "ca-central-1a", "network_type": "IPV4", "ca_cert_identifier": "rds-ca-rsa2048-g1",
        "parameter_group_name": f"{name}-postgres17", "option_group_name": "default:postgres-17", "license_model": "postgresql-license", "backup_retention_period": 7, "backup_window": "04:00-04:30", "backup_target": "region",
        "maintenance_window": "sun:05:00-sun:05:30", "copy_tags_to_snapshot": True, "deletion_protection": True, "skip_final_snapshot": False, "final_snapshot_identifier": f"{name}-final-20260101000000", "delete_automated_backups": True,
        "enabled_cloudwatch_logs_exports": ["postgresql", "upgrade"], "performance_insights_enabled": True, "performance_insights_retention_period": 7, "performance_insights_kms_key_id": f"arn:aws:kms:ca-central-1:{ACCOUNT}:key/2",
        "database_insights_mode": "standard", "monitoring_interval": 0, "monitoring_role_arn": "", "apply_immediately": False, "allow_major_version_upgrade": False, "auto_minor_version_upgrade": True, "iam_database_authentication_enabled": False,
        "dedicated_log_volume": False, "customer_owned_ip_enabled": False, "character_set_name": "", "nchar_character_set_name": "", "timezone": "", "replicas": [], "replicate_source_db": "", "replicate_source_db_cluster": "", "master_user_secret": [], "listener_endpoint": [], "restore_to_point_in_time": [], "snapshot_identifier": None, "tags": {}, "tags_all": {}, "domain": "", "domain_iam_role_name": "", "sensitive_attributes": ["password", "password_wo"],
    } | instance
    def logs(kind): return {"id": f"/aws/rds/instance/{name}/{kind}", "name": f"/aws/rds/instance/{name}/{kind}", "name_prefix": "", "arn": f"arn:aws:logs:ca-central-1:{ACCOUNT}:log-group:/aws/rds/instance/{name}/{kind}", "retention_in_days": 30, "kms_key_id": "", "skip_destroy": False, "log_group_class": "STANDARD", "deletion_protection_enabled": False, "tags": {}, "tags_all": {}, "region": "ca-central-1"}
    return {
        DB: base,
        "aws_db_subnet_group.this": {"id": name, "name": name, "name_prefix": "", "arn": f"arn:aws:rds:ca-central-1:{ACCOUNT}:subgrp:{name}", "description": "Subnets of the RDS instance of the same name", "subnet_ids": ["subnet-1", "subnet-2"], "supported_network_types": ["IPV4"], "vpc_id": "vpc-1", "tags": {}, "tags_all": {}, "region": "ca-central-1"},
        "aws_db_parameter_group.this": {"id": f"{name}-postgres17", "name": f"{name}-postgres17", "name_prefix": "", "arn": f"arn:aws:rds:ca-central-1:{ACCOUNT}:pg:{name}-postgres17", "description": f"Parameters of the RDS instance {name}", "family": "postgres17", "parameter": [], "skip_destroy": False, "tags": {}, "tags_all": {}, "region": "ca-central-1"},
        'aws_cloudwatch_log_group.this["postgresql"]': logs("postgresql"),
        'aws_cloudwatch_log_group.this["upgrade"]': logs("upgrade"),
    }


def oracle(database):
    """An Oracle database that the module created, with no connection string, and the name that RDS reports."""
    found = state(engine="oracle-se2", engine_version="19", engine_lifecycle_support="", instance_class="db.m7i.large", license_model="license-included", db_name=database, port=1521, parameter_group_name="CASE-oracle-se2-19", option_group_name="default:oracle-se2-19", enabled_cloudwatch_logs_exports=["alert"])
    group = found["aws_db_parameter_group.this"] | {"id": "CASE-oracle-se2-19", "name": "CASE-oracle-se2-19", "family": "oracle-se2-19"}
    logs = found.pop('aws_cloudwatch_log_group.this["postgresql"]')
    del found['aws_cloudwatch_log_group.this["upgrade"]']
    alert = {key: value.replace("/postgresql", "/alert") if isinstance(value, str) else value for key, value in logs.items()}
    return found | {"aws_db_parameter_group.this": group, 'aws_cloudwatch_log_group.this["alert"]': alert} | secret_state(database=None, port=1521, product="oracle", templates={})


ORACLE = call(engine='"oracle-se2"', engine_version='"19"', instance_class='"db.m7i.large"', license_model='"license-included"', database_name=None, connection_strings=None)
VERSION = "aws_secretsmanager_secret_version"
PITR = [{"source_db_instance_identifier": "old", "source_db_instance_automated_backups_arn": "", "source_dbi_resource_id": "", "restore_time": "", "use_latest_restorable_time": True}]
CASES = {
    "no-change": case(call(), state() | secret_state()),
    "grown-by-aws": case(call(), state(allocated_storage=33) | secret_state()),
    "other-class": case(call(instance_class='"db.t4g.small"'), state() | secret_state(), {DB: "update"}),
    "new-password": case(call(password="{ version = 2 }"), state() | secret_state(), {DB: "update", f"{VERSION}.password[0]": "replace", f"{VERSION}.connection[0]": "replace"}),
    "new-template": case(call(connection_strings='{ api = "mysql://{host}" }'), state() | secret_state(), {f"{VERSION}.connection[0]": "replace"}),
    # Somebody deleted the secret by hand: the database gets the new password in the same apply.
    "secret-lost": case(call(), state(), {DB: "update", "aws_secretsmanager_secret.this[0]": "create", f"{VERSION}.initial[0]": "create", f"{VERSION}.password[0]": "create", f"{VERSION}.connection[0]": "create"}),
    "major-upgrade": case(call(engine_version='"18"', allow_major_version_upgrade="true"), state() | secret_state(), {DB: "update", "aws_db_parameter_group.this": "create_then_delete"}),
    "upgrade-with-the-whole-version": case(call(engine_version='"18.3"', allow_major_version_upgrade="true"), state() | secret_state(), {DB: "update", "aws_db_parameter_group.this": "create_then_delete"}),
    "back-to-the-major-version": case(call(), state(engine_version="17.6") | secret_state(), {DB: "update"}),
    "restore-taken-out": case(call(), state(restore_to_point_in_time=PITR) | secret_state()),
    "snapshot-taken-out": case(call(), state(snapshot_identifier="old-snapshot") | secret_state()),
    "restore-kept": case(call(restore='{ point_in_time = { source_name = "old" } }'), state(restore_to_point_in_time=PITR) | secret_state()),
    "promoted": case(call(), state(replicate_source_db="arn:aws:rds:ca-central-1:123456789012:db:primary", backup_retention_period=0, skip_final_snapshot=True, password_wo_version=None) | {k: v for k, v in secret_state().items() if "password" not in k and "initial" not in k}, {DB: "update", f"{VERSION}.initial[0]": "create", f"{VERSION}.password[0]": "create", f"{VERSION}.connection[0]": "replace"}),
    "replica-kept": case(
        call(engine=None, engine_version=None, storage=None, database_name=None, replica_of=f'{{ arn = "arn:aws:rds:ca-central-1:{ACCOUNT}:db:primary", engine = "postgres", engine_version = "17", port = 5432, database_name = "orders", secret_arn = "arn:aws:secretsmanager:ca-central-1:{ACCOUNT}:secret:primary-credentials-AbCdEf", password_version_id = "password-version", storage = {{ size = 20 }} }}'),
        state(replicate_source_db=f"arn:aws:rds:ca-central-1:{ACCOUNT}:db:primary", backup_retention_period=0, skip_final_snapshot=True, password_wo_version=None)
        | {k: v for k, v in secret_state().items() if "password" not in k and "initial" not in k},
    ),
    "without-protection": case(call(deletion_protection="false", final_snapshot="false"), state() | secret_state(), {DB: "update"}),
    "extended-support-later": case(call(extended_support="true"), state() | secret_state(), {DB: "update"}),
    # Nothing in the call recreates a database that exists.
    "other-engine": case(call(engine='"mysql"', engine_version='"8.4"'), state() | secret_state(), refused="engine cannot change"),
    "other-username": case(call(username='"other"'), state() | secret_state(), refused="username cannot change"),
    "other-database-name": case(call(database_name='"other"'), state() | secret_state(), refused="database_name cannot change"),
    "other-key": case(call(encryption='{ kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/9" }'), state() | secret_state(), refused="encryption cannot change"),
    "without-encryption": case(call(encryption="{ enabled = false }"), state() | secret_state(), refused="encryption cannot change"),
    "other-locale": case(call(locale='{ timezone = "UTC" }'), state() | secret_state(), refused="locale cannot change"),
    # The primary had a main user of its own, which the promoted call does not tell.
    "promoted-without-its-username": case(call(), state(username="ordersadmin", replicate_source_db="arn:aws:rds:ca-central-1:123456789012:db:primary", backup_retention_period=0, skip_final_snapshot=True, password_wo_version=None) | {k: v for k, v in secret_state(username="ordersadmin").items() if "password" not in k and "initial" not in k}, refused="username cannot change"),
    # AWS may not tell the name of the first database of a replica.
    "promoted-without-a-database-name": case(call(), state(db_name="", replicate_source_db="arn:aws:rds:ca-central-1:123456789012:db:primary", backup_retention_period=0, skip_final_snapshot=True, password_wo_version=None) | {k: v for k, v in secret_state().items() if "password" not in k and "initial" not in k}, {DB: "update", f"{VERSION}.initial[0]": "create", f"{VERSION}.password[0]": "create", f"{VERSION}.connection[0]": "replace"}),
    # AWS keeps the first database, and a call without its name would move the URLs to "postgres".
    "database-name-taken-out": case(call(database_name=None), state() | secret_state(), refused="database_name cannot be taken out"),
    "promoted-without-its-database-name": case(call(database_name=None), state(replicate_source_db="arn:aws:rds:ca-central-1:123456789012:db:primary", backup_retention_period=0, skip_final_snapshot=True, password_wo_version=None) | {k: v for k, v in secret_state().items() if "password" not in k and "initial" not in k}, refused="database_name cannot be taken out"),
    "restored-without-its-database-name": case(call(database_name=None, restore='{ point_in_time = { source_name = "old" } }'), state(restore_to_point_in_time=PITR) | secret_state(), refused="database_name cannot be taken out"),
    # What RDS may report for a database that was created without a name, which a call may give it later.
    "no-database-name": case(call(database_name=None), state(db_name="") | secret_state(database=None)),
    "database-name-of-postgres-itself": case(call(database_name=None), state(db_name="postgres") | secret_state(database=None)),
    "database-name-of-oracle-itself": case(ORACLE, oracle("ORCL")),
    "oracle-database-name-taken-out": case(ORACLE, oracle("ORDERS"), refused="database_name cannot be taken out"),
    "database-name-added": case(call(), state(db_name="") | secret_state(database=None), {f"{VERSION}.connection[0]": "replace"}),
    "restore-on-existing": case(call(restore='{ snapshot = "some-snapshot" }'), state() | secret_state(), refused="restore only counts when the database is created"),
    "renamed": case(call(name='"CASE-new"'), state() | secret_state(), refused="name cannot change"),
}
