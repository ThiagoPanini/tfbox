"""What the module does to a cluster that already exists, planned with the real provider by check:plans.

Most of these cases guard something that the provider plans wrong: it would recreate the cluster, ignore
the change in silence, or leave a difference in every plan. When one turns red after a new version of the
provider, see whether the module still needs its way around it.
"""

import hashlib
import json

ACCOUNT = "123456789012"
CLUSTER = "aws_rds_cluster.this"
GROUP = "aws_rds_cluster_parameter_group.this"
LOCK = "aws_cloudwatch_log_group.deletion_protection"
SECRET_RESOURCE = "aws_secretsmanager_secret.this[0]"
VERSION = "aws_secretsmanager_secret_version"
# Without the name of the case, because they are part of a hash.
HOST = "orders.cluster-abcdefgh.ca-central-1.rds.amazonaws.com"
READER = "orders.cluster-ro-abcdefgh.ca-central-1.rds.amazonaws.com"
SECRET = f"arn:aws:secretsmanager:ca-central-1:{ACCOUNT}:secret:CASE-credentials-AbCdEf"
ROLE = f"arn:aws:iam::{ACCOUNT}:role/CASE-monitoring"
TEMPLATE = "{username}:{password}@{host}:{port}/{database}"
# The secret of the rds-instance of a replica, and the ID of the version that the replica reads in it.
SOURCE_SECRET = f"arn:aws:secretsmanager:ca-central-1:{ACCOUNT}:secret:primary-credentials-AbCdEf"
SOURCE_VERSION = "source-password-version"


def instance_of(key):
    return f'aws_rds_cluster_instance.this["{key}"]'


def number(text):
    """The number that the module derives from a text, as in parseint(substr(sha1(text), 0, 7), 16)."""
    return int(hashlib.sha1(text.encode()).hexdigest()[:7], 16)


def compact(value):
    """A value as jsonencode writes it."""
    return json.dumps(value, separators=(",", ":"), sort_keys=True)


def answer(operation, request, resources):
    """Who reads the stored password during the plan is the ephemeral resource. In a replica it reads the version of
    the source, in the secret of the source, and no other one has it."""
    if operation == "GetSecretValue" and (request["VersionId"] == SOURCE_VERSION) == (request["SecretId"] == SOURCE_SECRET):
        return {"ARN": request["SecretId"], "Name": "x", "VersionId": request["VersionId"], "SecretString": "stored-password", "VersionStages": ["password-1"]}
    return None


def call(**changes):
    """A call of the module: PostgreSQL with one connection string, and what the case changes."""
    arguments = {
        "name": '"CASE"', "engine": '"aurora-postgresql"', "engine_version": '"17"', "capacity": "{ min = 0.5, max = 4 }", "database_name": '"orders"',
        "subnet_ids": '["subnet-1", "subnet-2"]', "security_group_ids": '["sg-1"]', "connection_strings": f'{{ api = "{TEMPLATE}" }}',
    } | changes
    return "\n".join(f"  {key} = {value}" for key, value in arguments.items() if value is not None)


def mysql(**changes):
    return call(**{"engine": '"aurora-mysql"', "engine_version": '"8.4"'} | changes)


def busy(**changes):
    """A call with a minimum of 2 ACUs, which leaves Database Insights on."""
    return call(**{"capacity": "{ min = 2, max = 4 }"} | changes)


def scaling(minimum, maximum, pause=0):
    return [{"min_capacity": minimum, "max_capacity": maximum, "seconds_until_auto_pause": pause}]


# What AWS reports with Database Insights on.
INSIGHTS = {"performance_insights_enabled": True, "performance_insights_retention_period": 7, "performance_insights_kms_key_id": f"arn:aws:kms:ca-central-1:{ACCOUNT}:key/2"}


def instance_state(key, name="CASE", **more):
    identifier = f"{name}-{key}"
    return {
        "id": identifier, "identifier": identifier, "identifier_prefix": "", "cluster_identifier": name, "arn": f"arn:aws:rds:ca-central-1:{ACCOUNT}:db:{identifier}", "dbi_resource_id": f"db-{key}", "region": "ca-central-1",
        "engine": "aurora-postgresql", "engine_version": "17", "engine_version_actual": "17.5", "instance_class": "db.serverless", "promotion_tier": 1, "availability_zone": "ca-central-1a", "db_subnet_group_name": name,
        "db_parameter_group_name": "default.aurora-postgresql17", "auto_minor_version_upgrade": True, "apply_immediately": False, "publicly_accessible": False, "force_destroy": True, "ca_cert_identifier": "rds-ca-rsa2048-g1",
        "copy_tags_to_snapshot": False, "custom_iam_instance_profile": "", "endpoint": f"{identifier}.abcdefgh.ca-central-1.rds.amazonaws.com", "kms_key_id": f"arn:aws:kms:ca-central-1:{ACCOUNT}:key/1", "storage_encrypted": True,
        "monitoring_interval": 0, "monitoring_role_arn": "", "network_type": "IPV4", "port": 5432, "preferred_backup_window": "04:00-04:30", "preferred_maintenance_window": "sun:05:00-sun:05:30", "writer": key == "1",
        "performance_insights_enabled": False, "performance_insights_retention_period": 0, "performance_insights_kms_key_id": "", "tags": {}, "tags_all": {}, "timeouts": {"create": "24h", "delete": None, "update": None},
    } | more


def log_group(name, path, retention, protected=False):
    return {"id": path, "name": path, "name_prefix": "", "arn": f"arn:aws:logs:ca-central-1:{ACCOUNT}:log-group:{path}", "retention_in_days": retention, "kms_key_id": "", "skip_destroy": False, "log_group_class": "STANDARD", "deletion_protection_enabled": protected, "tags": {}, "tags_all": {}, "region": "ca-central-1"}


def secret_state(name="CASE", version="password-version", username="dbadmin", database="orders", port=5432, engine="aurora-postgresql", label="password-1", templates={"api": TEMPLATE}):
    secret = SECRET.replace("CASE", name)

    def held(identifier, wo, stages):
        return {"id": f"{secret}|{identifier}", "arn": secret, "secret_arn": secret, "secret_id": secret, "version_id": identifier, "version_stages": stages, "has_secret_string_wo": True, "secret_string_wo_version": wo, "region": "ca-central-1", "secret_string": "", "secret_binary": "", "sensitive_attributes": ["secret_string", "secret_binary", "secret_string_wo"]}

    return {
        SECRET_RESOURCE: {"id": secret, "arn": secret, "name": f"{name}-credentials", "name_prefix": "", "description": f"Master user and connection strings of the Aurora cluster {name}", "recovery_window_in_days": 0, "force_overwrite_replica_secret": False, "kms_key_id": "", "policy": "", "replica": [], "tags": {}, "tags_all": {}, "region": "ca-central-1"},
        f"{VERSION}.initial[0]": held("initial-version", 1, ["initial", "AWSPREVIOUS"]),
        f"{VERSION}.password[0]": held(version, 1, [label]),
        f"{VERSION}.connection[0]": held("connection-version", number(compact([templates, engine, HOST, READER, port, username, database, version])), ["AWSCURRENT"]),
    }


def state(name="CASE", instances=("1",), instance={}, parameters=(), secret={}, **cluster):
    """A cluster that the module created, with its groups, log groups, secret and lock.

    instances: the keys of the instances; instance: what every one of them has that is not the default;
    secret: the arguments of secret_state; cluster: the attributes of the cluster that are not the default.
    """
    engine = cluster.get("engine", "aurora-postgresql")
    family = engine + ("17" if engine == "aurora-postgresql" else "8.4")
    family = cluster.pop("family", family)
    group = f"{name}-{family.replace('.', '-')}"
    log = "postgresql" if engine == "aurora-postgresql" else "error"
    found = {
        "schema_version": 1, "id": name, "cluster_identifier": name, "cluster_identifier_prefix": "", "arn": f"arn:aws:rds:ca-central-1:{ACCOUNT}:cluster:{name}", "cluster_resource_id": "cluster-ABC", "region": "ca-central-1",
        "engine": "aurora-postgresql", "engine_version": "17", "engine_version_actual": "17.5", "engine_mode": "provisioned", "engine_lifecycle_support": "open-source-rds-extended-support-disabled", "cluster_scalability_type": "",
        "endpoint": HOST, "reader_endpoint": READER, "hosted_zone_id": "Z1", "port": 5432, "network_type": "IPV4",
        "availability_zones": ["ca-central-1a", "ca-central-1b", "ca-central-1d"], "cluster_members": [f"{name}-{key}" for key in instances], "db_subnet_group_name": name, "db_cluster_parameter_group_name": group, "vpc_security_group_ids": ["sg-1"],
        "database_name": "orders", "master_username": "dbadmin", "master_password": None, "master_password_wo_version": number("password-version"), "manage_master_user_password": None, "master_user_secret": [], "master_user_secret_kms_key_id": None,
        "storage_encrypted": True, "kms_key_id": f"arn:aws:kms:ca-central-1:{ACCOUNT}:key/1", "storage_type": "", "allocated_storage": 1, "iops": 0, "backtrack_window": 0,
        "backup_retention_period": 7, "preferred_backup_window": "04:00-04:30", "preferred_maintenance_window": "sun:05:00-sun:05:30", "copy_tags_to_snapshot": True, "deletion_protection": True, "skip_final_snapshot": False,
        "final_snapshot_identifier": f"{name}-final-20260101000000", "delete_automated_backups": True, "apply_immediately": False, "allow_major_version_upgrade": False, "auto_minor_version_upgrade": True,
        "enabled_cloudwatch_logs_exports": [log], "enable_http_endpoint": False, "iam_database_authentication_enabled": False, "iam_roles": [], "enable_global_write_forwarding": False, "enable_local_write_forwarding": False,
        "database_insights_mode": "standard", "performance_insights_enabled": False, "performance_insights_retention_period": 0, "performance_insights_kms_key_id": "", "monitoring_interval": 0, "monitoring_role_arn": "",
        "serverlessv2_scaling_configuration": scaling(0.5, 4), "scaling_configuration": [], "restore_to_point_in_time": [], "s3_import": [], "snapshot_identifier": None, "source_region": None, "global_cluster_identifier": "",
        "replication_source_identifier": "", "publicly_accessible": False, "ca_certificate_identifier": "", "ca_certificate_valid_till": "", "db_cluster_instance_class": "", "db_instance_parameter_group_name": None, "db_system_id": "",
        "domain": "", "domain_iam_role_name": "", "upgrade_rollout_order": "second", "tags": {}, "tags_all": {}, "timeouts": {"create": "24h", "delete": None, "update": None},
        "sensitive_attributes": ["master_password", "master_password_wo"],
    } | cluster
    return {
        CLUSTER: found,
        GROUP: {"id": group, "name": group, "name_prefix": "", "arn": f"arn:aws:rds:ca-central-1:{ACCOUNT}:cluster-pg:{group}", "family": family, "description": f"Parameters of the Aurora cluster {name}", "parameter": list(parameters), "tags": {}, "tags_all": {}, "region": "ca-central-1"},
        "aws_db_subnet_group.this": {"id": name, "name": name, "name_prefix": "", "arn": f"arn:aws:rds:ca-central-1:{ACCOUNT}:subgrp:{name}", "description": "Subnets of the Aurora cluster of the same name", "subnet_ids": ["subnet-1", "subnet-2"], "supported_network_types": ["IPV4"], "vpc_id": "vpc-1", "tags": {}, "tags_all": {}, "region": "ca-central-1"},
        f'aws_cloudwatch_log_group.this["{log}"]': log_group(name, f"/aws/rds/cluster/{name}/{log}", 30),
        LOCK: log_group(name, f"/aws/rds/cluster/{name}/deletion-protection", 0, protected=True),
    } | {instance_of(key): instance_state(key, name, **instance) for key in instances} | secret_state(name, **secret)


MYSQL_SECRET = {"engine": "aurora-mysql", "port": 3306}


def mysql_state(version="8.4", actual="8.4.mysql_aurora.8.4.5", **more):
    """A cluster of MySQL that the module created."""
    family = "aurora-mysql" + ".".join(version.split(".")[:2])
    instance = {"engine": "aurora-mysql", "engine_version": version, "engine_version_actual": actual, "port": 3306} | more.pop("instance", {})
    return state(**{"engine": "aurora-mysql", "engine_version": version, "engine_version_actual": actual, "port": 3306, "family": family, "secret": MYSQL_SECRET, "instance": instance} | more)


def without_secret(found):
    return {address: attributes for address, attributes in found.items() if not address.startswith("aws_secretsmanager")}


def parameter(name, value):
    return {"name": name, "value": value, "apply_method": "immediate"}


FIXED = {"instance_class": "db.r6g.large"}
# A cluster that was born in a fixed class has no range, and Database Insights on.
NEVER_SERVERLESS = {"serverlessv2_scaling_configuration": [], **INSIGHTS}
MONITORED = {"monitoring_interval": 60, "monitoring_role_arn": ROLE}
MONITORING = {
    "aws_iam_role.monitoring[0]": {"id": "CASE-monitoring", "name": "CASE-monitoring", "arn": ROLE, "description": "Lets RDS write the operating system metrics of the instances of CASE to CloudWatch Logs", "assume_role_policy": compact({"Version": "2012-10-17", "Statement": [{"Effect": "Allow", "Action": "sts:AssumeRole", "Principal": {"Service": "monitoring.rds.amazonaws.com"}}]}), "path": "/", "max_session_duration": 3600, "force_detach_policies": False, "name_prefix": "", "permissions_boundary": "", "unique_id": "AROAEXAMPLE", "create_date": "2026-01-01T00:00:00Z", "managed_policy_arns": [], "inline_policy": [], "tags": {}, "tags_all": {}},
    "aws_iam_role_policy_attachment.monitoring[0]": {"id": "CASE-monitoring/arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole", "role": "CASE-monitoring", "policy_arn": "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"},
}
TWO = '{ "1" = {}, "2" = {} }'
CLONE = [{"source_cluster_identifier": "old", "source_cluster_resource_id": "", "restore_type": "copy-on-write", "restore_to_time": "", "use_latest_restorable_time": True}]
FULL_COPY = [CLONE[0] | {"restore_type": "full-copy"}]
RESTORE_REFUSED = "restore only counts when the cluster is created"
OPEN_REFUSED = "restore a snapshot of the source with a key"
SOURCE = f"arn:aws:rds:ca-central-1:{ACCOUNT}:db:primary"
REPLICA_OF = f'{{ arn = "{SOURCE}", engine = "postgres", username = "dbadmin", database_name = "orders", secret_arn = "{SOURCE_SECRET}", password_version_id = "{SOURCE_VERSION}" }}'


def replica(secret={}, **more):
    """A cluster that still is a replica: AWS tells its source, and its secret has only the version that the
    applications read, with the password of the source."""
    found = state(replication_source_identifier=SOURCE, master_password_wo_version=None, secret={"version": SOURCE_VERSION} | secret, **more)
    return {address: attributes for address, attributes in found.items() if not address.endswith((".initial[0]", ".password[0]"))}


# What a promotion does: the cluster gets a password of its own, and the secret gets it in the same apply.
PROMOTION = {CLUSTER: "update", f"{VERSION}.initial[0]": "create", f"{VERSION}.password[0]": "create", f"{VERSION}.connection[0]": "replace"}
NEW_SECRET = {SECRET_RESOURCE: "create", f"{VERSION}.initial[0]": "create", f"{VERSION}.password[0]": "create", f"{VERSION}.connection[0]": "create"}
NEW_URL = {f"{VERSION}.connection[0]": "replace"}
UPDATE = {CLUSTER: "update"}
EVERY_PART = [CLUSTER, instance_of("1"), GROUP, "aws_db_subnet_group.this", 'aws_cloudwatch_log_group.this["postgresql"]', LOCK]

CASES = {
    "no-change": case(call(), state()),
    "two-instances": case(call(instances=TWO), state(instances=("1", "2"))),
    # The postconditions of the capacity and of the version must let a new cluster be born with the pause.
    "new-cluster-with-the-pause": case(call(capacity="{ min = 0, max = 1 }"), {}, dict.fromkeys(EVERY_PART, "create") | NEW_SECRET),

    # Capacity.
    "wider-range": case(call(capacity="{ min = 0.5, max = 8 }"), state(), UPDATE),
    "narrower-range": case(call(capacity="{ min = 0.5, max = 2 }"), state(), UPDATE),
    "pause-on-from-half": case(call(capacity="{ min = 0, max = 4 }"), state(), UPDATE),
    "pause-on-with-seconds": case(call(capacity="{ min = 0, max = 4, pause_after = 600 }"), state(), UPDATE),
    "pause-kept": case(call(capacity="{ min = 0, max = 4 }"), state(serverlessv2_scaling_configuration=scaling(0, 4, 300))),
    "pause-off": case(call(), state(serverlessv2_scaling_configuration=scaling(0, 4, 300)), UPDATE),
    "pause-off-to-one": case(call(capacity="{ min = 1, max = 4 }"), state(serverlessv2_scaling_configuration=scaling(0, 4, 300)), UPDATE),
    # The provider ignores this one (hashicorp/terraform-provider-aws#44468).
    "pause-on-from-one": case(call(capacity="{ min = 0, max = 4 }"), state(serverlessv2_scaling_configuration=scaling(1, 4)), refused="capacity.min cannot go from 1 to 0 in one apply"),
    "fixed-class-keeping-capacity": case(busy(instance_class='"db.r6g.large"'), state(serverlessv2_scaling_configuration=scaling(2, 4), **INSIGHTS), {instance_of("1"): "update"}),
    # Below 2 ACUs, leaving db.serverless also turns Database Insights on.
    "fixed-class-turns-insights-on": case(call(instance_class='"db.r6g.large"'), state(), UPDATE | {instance_of("1"): "update"}),
    # AWS never takes the range out, and the provider would insist in every plan (hashicorp/terraform-provider-aws#32381).
    "capacity-taken-out": case(call(instance_class='"db.r6g.large"', capacity=None), state(), refused="capacity cannot be taken out"),
    "fixed-class-always": case(call(instance_class='"db.r6g.large"', capacity=None), state(instance=FIXED, **NEVER_SERVERLESS)),
    "fixed-to-serverless": case(call(), state(instance=FIXED, **NEVER_SERVERLESS), UPDATE | {instance_of("1"): "update"}),

    # What the cluster and its instances change in place.
    "io-optimized": case(call(io_optimized="true"), state(), UPDATE),
    # Without storage_type, it would not go back (hashicorp/terraform-provider-aws#39267).
    "back-from-io-optimized": case(call(), state(storage_type="aurora-iopt1"), UPDATE),
    "data-api-on": case(call(data_api="true"), state(), UPDATE),
    "insights-on": case(call(database_insights='{ mode = "standard" }'), state(), UPDATE),
    "insights-off": case(busy(database_insights="null"), state(serverlessv2_scaling_configuration=scaling(2, 4), **INSIGHTS), UPDATE),
    # AWS turns the collection on in the instances by itself, which the module does not write.
    "insights-of-the-instances": case(busy(), state(serverlessv2_scaling_configuration=scaling(2, 4), instance=INSIGHTS, **INSIGHTS)),
    "monitoring-on": case(call(enhanced_monitoring="{}"), state(), dict.fromkeys(MONITORING, "create") | {instance_of("1"): "update"}),
    # Written in the cluster too, the instances would differ in every plan (hashicorp/terraform-provider-aws#43487).
    "monitoring-kept": case(call(enhanced_monitoring="{}"), state(instance=MONITORED) | MONITORING),
    "monitoring-kept-as-the-cluster-reports-it": case(call(enhanced_monitoring="{}"), state(instance=MONITORED, **MONITORED) | MONITORING),

    # Versions of PostgreSQL.
    "minor-by-aws": case(call(), state(engine_version_actual="17.7")),
    "whole-version": case(call(engine_version='"17.5"'), state()),
    "whole-version-left-behind-by-aws": case(call(engine_version='"17.5"'), state(engine_version="17.5", engine_version_actual="17.7")),
    "whole-version-left-behind-with-another-change": case(call(engine_version='"17.5"', capacity="{ min = 0.5, max = 8 }"), state(engine_version="17.5", engine_version_actual="17.7"), UPDATE),
    "newer-minor-asked-for": case(call(engine_version='"17.7"'), state(engine_version="17.5"), UPDATE),
    "back-to-the-major-alone": case(call(), state(engine_version="17.5")),
    "tls-of-16": case(call(engine_version='"16"'), state(family="aurora-postgresql16", engine_version="16", engine_version_actual="16.8", parameters=[parameter("rds.force_ssl", "1")])),
    # The provider ignores a smaller version in silence.
    "smaller-major": case(call(engine_version='"16"'), state(), refused="engine_version cannot go back"),
    # The instances only change in apply_immediately.
    "major-upgrade": case(call(engine_version='"18"', allow_major_version_upgrade="true"), state(), UPDATE | {GROUP: "create_then_delete", instance_of("1"): "update"}),
    "major-upgrade-to-a-whole-version": case(call(engine_version='"18.1"', allow_major_version_upgrade="true"), state(), UPDATE | {GROUP: "create_then_delete", instance_of("1"): "update"}),
    # With the permission already there, nothing changes in the instances: with engine_version, the plan of an
    # upgrade would be inconsistent (hashicorp/terraform-provider-aws#31529).
    "major-upgrade-without-touching-the-instances": case(
        call(engine_version='"18"', allow_major_version_upgrade="true"),
        state(allow_major_version_upgrade=True, apply_immediately=True, instance={"apply_immediately": True}),
        UPDATE | {GROUP: "create_then_delete"},
    ),

    # Versions of MySQL.
    "mysql-no-change": case(mysql(), mysql_state()),
    "mysql-minor-by-aws": case(mysql(), mysql_state(actual="8.4.mysql_aurora.8.4.12")),
    "mysql-whole-version": case(mysql(engine_version='"8.4.mysql_aurora.8.4.5"'), mysql_state()),
    "mysql-whole-version-left-behind-by-aws": case(mysql(engine_version='"8.4.mysql_aurora.8.4.5"'), mysql_state(version="8.4.mysql_aurora.8.4.5", actual="8.4.mysql_aurora.8.4.12")),
    "mysql-back-to-the-major-alone": case(mysql(), mysql_state(version="8.4.mysql_aurora.8.4.5")),
    "mysql-newer-minor-asked-for": case(mysql(engine_version='"8.4.mysql_aurora.8.4.12"'), mysql_state(version="8.4.mysql_aurora.8.4.5"), UPDATE),
    "mysql-tls-of-8-0": case(mysql(engine_version='"8.0"'), mysql_state(version="8.0", actual="8.0.mysql_aurora.3.14.0", parameters=[parameter("require_secure_transport", "ON")])),
    "mysql-smaller-major": case(mysql(engine_version='"8.0"'), mysql_state(), refused="engine_version cannot go back"),
    "mysql-major-upgrade": case(
        mysql(allow_major_version_upgrade="true"),
        mysql_state(version="8.0", actual="8.0.mysql_aurora.3.14.0", parameters=[parameter("require_secure_transport", "ON")]),
        UPDATE | {GROUP: "create_then_delete", instance_of("1"): "update"},
    ),

    # What AWS or somebody else did, which the module leaves alone.
    # The provider does not send it in a change (the module warns of the difference).
    "extended-support-of-a-clone": case(call(), state(engine_lifecycle_support="open-source-rds-extended-support")),
    "extended-support-later": case(call(extended_support="true"), state()),
    "global-made-outside": case(call(), state(global_cluster_identifier="g")),

    # Restores and clones. Taking restore out leaves the cluster alone, and it cannot be added to one that exists.
    "snapshot-taken-out": case(call(), state(snapshot_identifier="old-snapshot")),
    "snapshot-kept": case(call(restore='{ snapshot = "old-snapshot" }'), state(snapshot_identifier="old-snapshot")),
    "point-in-time-taken-out": case(call(), state(restore_to_point_in_time=FULL_COPY)),
    "point-in-time-kept": case(call(restore='{ point_in_time = { source_name = "old" } }'), state(restore_to_point_in_time=FULL_COPY)),
    "clone-taken-out": case(call(), state(restore_to_point_in_time=CLONE)),
    "clone-kept": case(call(restore='{ clone_of = "old" }'), state(restore_to_point_in_time=CLONE)),
    "snapshot-on-existing": case(call(restore='{ snapshot = "some-snapshot" }'), state(), refused=RESTORE_REFUSED),
    "point-in-time-on-existing": case(call(restore='{ point_in_time = { source_name = "old" } }'), state(), refused=RESTORE_REFUSED),
    "clone-on-existing": case(call(restore='{ clone_of = "old" }'), state(), refused=RESTORE_REFUSED),
    # A source that is not encrypted gives an open cluster without a key, which only shows after AWS creates it.
    "restored-open": case(call(restore='{ snapshot = "open" }'), state(snapshot_identifier="open", storage_encrypted=False, kms_key_id=""), refused=OPEN_REFUSED),
    "cloned-open": case(call(restore='{ clone_of = "old" }'), state(restore_to_point_in_time=CLONE, storage_encrypted=False, kms_key_id=""), refused=OPEN_REFUSED),
    "replica-open": case(call(replica_of=REPLICA_OF), replica(storage_encrypted=False, kms_key_id=""), refused="write encryption.kms_key_arn and keep replica_of"),
    "restored-with-its-own-key": case(
        call(restore='{ snapshot = "open" }', encryption=f'{{ kms_key_arn = "arn:aws:kms:ca-central-1:{ACCOUNT}:key/9" }}'),
        state(snapshot_identifier="open", kms_key_id=f"arn:aws:kms:ca-central-1:{ACCOUNT}:key/9"),
    ),

    # Replicas and their promotion, which recreates nothing.
    "replica-kept": case(call(replica_of=REPLICA_OF), replica()),
    "replica-with-two-instances-kept": case(call(replica_of=REPLICA_OF, instances=TWO), replica(instances=("1", "2"))),
    "promoted": case(call(), replica(), PROMOTION),
    "promoted-with-the-whole-version": case(call(engine_version='"17.5"'), replica(engine_version="17.5"), PROMOTION),
    "mysql-promoted-with-the-whole-version": case(
        mysql(engine_version='"8.4.mysql_aurora.8.4.5"'),
        replica(
            secret=MYSQL_SECRET, engine="aurora-mysql", engine_version="8.4.mysql_aurora.8.4.5", engine_version_actual="8.4.mysql_aurora.8.4.5",
            port=3306, family="aurora-mysql8.4", instance={"engine": "aurora-mysql", "port": 3306},
        ),
        PROMOTION,
    ),
    # AWS may not tell the name of the first database of a replica.
    "replica-without-a-database-name-kept": case(call(replica_of=REPLICA_OF), replica(database_name="")),
    "promoted-without-a-database-name": case(call(), replica(database_name=""), PROMOTION),
    "promoted-without-its-database-name": case(call(database_name=None), replica(), refused="database_name cannot be taken out"),
    "restored-without-its-database-name": case(
        call(database_name=None, restore='{ point_in_time = { source_name = "old" } }'), state(restore_to_point_in_time=FULL_COPY), refused="database_name cannot be taken out"
    ),
    "promoted-without-its-username": case(call(), replica(master_username="ordersadmin", secret={"username": "ordersadmin"}), refused="username cannot change"),
    # A copy keeps the username of its source, and the call has to write it, also later.
    "clone-with-another-username": case(call(restore='{ clone_of = "old" }', username='"other"'), state(restore_to_point_in_time=CLONE), refused="username cannot change"),
    # The provider only refuses this one at the apply, after the versions of the password are destroyed, which the
    # description of replica_of says.
    "replica-on-existing": case(
        call(replica_of=REPLICA_OF), state(),
        {CLUSTER: "update", f"{VERSION}.initial[0]": "delete", f"{VERSION}.password[0]": "delete", f"{VERSION}.connection[0]": "replace"},
    ),

    # Password and connection strings.
    "new-password": case(call(password="{ version = 2 }"), state(), UPDATE | {f"{VERSION}.password[0]": "replace", f"{VERSION}.connection[0]": "replace"}),
    "new-url": case(call(connection_strings=f'{{ api = "{TEMPLATE}", reports = "{{reader_host}}" }}'), state(), NEW_URL),
    # Somebody deleted the secret by hand: the cluster gets the new password in the same apply.
    "secret-lost": case(call(), without_secret(state()), UPDATE | NEW_SECRET),

    # Instances.
    "instance-added": case(call(instances=TWO), state(), {instance_of("2"): "create"}),
    "instance-removed": case(call(), state(instances=("1", "2")), {instance_of("2"): "delete"}),
    "other-class-in-one-instance": case(call(instances='{ "1" = {}, "2" = { instance_class = "db.r6g.large" } }'), state(instances=("1", "2")), {instance_of("2"): "update"}),
    "zone-written-as-it-is": case(call(instances='{ "1" = { availability_zone = "ca-central-1a" } }'), state()),
    # The provider would recreate the instance, which may be the only one.
    "zone-changed": case(call(instances='{ "1" = { availability_zone = "ca-central-1b" } }'), state(), refused="availability_zone cannot change"),
    "zone-of-another-instance": case(call(instances='{ "1" = {}, "2" = { availability_zone = "ca-central-1b" } }'), state(), {instance_of("2"): "create"}),

    # Protection.
    "protection-off": case(call(deletion_protection="false", final_snapshot="false"), state(), UPDATE | {LOCK: "update"}),

    # Nothing in the call recreates a cluster that exists.
    "other-engine": case(mysql(), state(), refused="engine cannot change"),
    "other-username": case(call(username='"other"'), state(), refused="username cannot change"),
    "other-database-name": case(call(database_name='"other"'), state(), refused="database_name cannot change"),
    # AWS keeps the first database, and a call without its name would move the URLs to "postgres".
    "database-name-taken-out": case(call(database_name=None), state(), refused="database_name cannot be taken out"),
    # What AWS may report for a cluster that was created without a name, which a call may give it later.
    "no-database-name": case(call(database_name=None), state(database_name="", secret={"database": None})),
    "database-name-of-postgres-itself": case(call(database_name=None), state(database_name="postgres", secret={"database": None})),
    "database-name-added": case(call(), state(database_name="", secret={"database": None}), NEW_URL),
    "other-key": case(call(encryption='{ kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/9" }'), state(), refused="encryption cannot change"),
    "renamed": case(call(name='"CASE-new"'), state(), refused="name cannot change"),
}

# AWS protects the cluster and not its instances, so this is what refuses the deletion, before anything else goes.
DELETED_FIRST = LOCK
