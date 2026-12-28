/**
 * Creates an Aurora cluster of PostgreSQL or MySQL, private and encrypted, with its
 * instances, a capacity that goes up and down between the limits that the call writes,
 * and a password that the module generates and keeps in a Secrets Manager secret, next
 * to the connection strings that each application reads, to write or to read. It also
 * creates the subnet group, the cluster parameter group, the security group and its
 * rules, the log groups, the protection that keeps the instances from being deleted
 * and, when asked, the role of the operating system metrics, the event notifications
 * and the associations of the roles of the engine. A restore or a clone of another
 * database is a call of the module with `restore`, and a replica of an `rds-instance`
 * database, until it is promoted, a call with `replica_of`.
 *
 * With an ECS service of this library, the database and the application are:
 *
 * ```hcl
 * module "database" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/rds-aurora/vX.Y.Z"
 *
 *   name           = "orders"
 *   engine         = "aurora-postgresql"
 *   engine_version = "17"
 *   capacity       = { min = 0.5, max = 4 }
 *   database_name  = "orders"
 *   subnet_ids     = module.vpc.isolated_subnet_ids
 *
 *   security_group = {
 *     vpc_id                    = module.vpc.vpc_id
 *     client_security_group_ids = { api = module.api.security_group_id }
 *   }
 *
 *   connection_strings = {
 *     api     = "postgresql+asyncpg://{username}:{password}@{host}:{port}/{database}"
 *     reports = "postgresql+asyncpg://{username}:{password}@{reader_host}:{port}/{database}"
 *   }
 * }
 *
 * module "api" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/ecs-service/vX.Y.Z"
 *
 *   # ...
 *   secrets = { DATABASE_URL = module.database.ecs_secrets["api"] }
 * }
 * ```
 *
 * By default, the database has no public address and refuses connections without TLS,
 * keeps 7 days of backup, refuses to be deleted, with its instances, network rules and
 * secret, and leaves a final snapshot when it is, gets the minor upgrades by itself and
 * no major one, keeps its logs in CloudWatch for 30 days and is not enrolled in the paid
 * Extended Support. It has one instance, and Database Insights keeps 7 days, free, unless
 * a `db.serverless` instance may go below 2 ACUs or AWS refuses it in the class. More
 * instances, the pause (`capacity.min = 0`), Backtrack, I/O-Optimized, the Data API, IAM
 * logins, the metrics of the operating system and the notifications are only there when
 * asked.
 *
 * Each instance is paid apart, by the ACUs that it has at each moment, and a reader of
 * `promotion_tier` 0 or 1 grows with the writer. One instance of 0.5 ACU on for the
 * whole month costs about US$ 44 in `us-east-1` and US$ 91 in `sa-east-1`, plus the
 * disk, the I/O and the secret. The final snapshot is charged until someone deletes it.
 * The prices are on https://aws.amazon.com/rds/aurora/pricing/. `capacity` says how to
 * pause the compute, and what keeps a paused database awake.
 *
 * With one instance, AWS rebuilds it in the same zone when it fails, usually in less
 * than 10 minutes. AWS does not move it to another zone: if the whole zone fails, bring
 * the database back with an instance of another key, with an `availability_zone` in
 * another zone. With two, the other one takes over in less than 60 seconds. AWS does
 * not promise that two instances are born in different zones, so the plan warns when
 * all of them are in one.
 *
 * The password of the main user is never in the code, the plan or the state. The
 * secret, `<name>-credentials`, has one key for each connection string and the ones
 * that AWS uses in the secrets of a cluster: `engine`, `host`, `port`, `username`,
 * `password`, `dbname` and `dbClusterIdentifier`. To read it:
 *
 * - an ECS service needs an execution role with `secretsmanager:GetSecretValue` on
 *   `secret_arn`, plus `kms:Decrypt` with a key of yours, and a way to Secrets
 *   Manager, through a NAT gateway or an endpoint. The `ecs-service` module does not
 *   give the permission.
 * - a Lambda function does not get the secret as a task does: it reads it while it
 *   runs, by `secret_arn`. In Node 20 or later, checking the certificate of the
 *   database needs `NODE_EXTRA_CA_CERTS=/var/runtime/ca-cert.pem`.
 * - whoever runs `terraform plan` needs `secretsmanager:GetSecretValue` on it too,
 *   which `ReadOnlyAccess` does not have, and in a replica also on the secret of the
 *   source. Not with `password.managed_by_rds`, where the module reads no secret.
 *
 * The application uses the main user. Another one, with less power, and other
 * databases are created with SQL, such as in a migration.
 *
 * To change the password, raise `password.version`. Open connections stay, and new
 * ones with the previous password fail until the tasks are replaced, which
 * `ecs_secrets` does in the same apply. Who reads the secret some other way does not
 * learn of the change.
 *
 * Nothing in the call recreates a cluster that exists. A change of `name`, `engine`,
 * `username`, `database_name` or `encryption` is refused at the plan, and so is adding
 * `restore`, taking `database_name` or `capacity` out, a new zone for an instance, a
 * smaller major version and a `capacity.min` that goes from 1 or more to 0. The message
 * says what to write. Taking `restore` out changes nothing. To recreate the cluster on
 * purpose, use `terraform apply -replace`. Do not `import` a database into this module,
 * which would change its password.
 *
 * A change of capacity applies at once and interrupts nothing. A change of class, of
 * version or of the port restarts or stops the database. The port changes at once, and
 * the others wait for the maintenance window, unless `apply_immediately` or an upgrade of
 * major version applies them. To change the class with the database running, add an
 * instance with the new one, apply, and take the old one out in the next apply: if the
 * old one was writing, there is one failover, usually of less than a minute. Changing
 * the class of every instance at once stops them together.
 *
 * To upgrade the major version, take a snapshot, and write the new version and
 * `allow_major_version_upgrade` in the same change: the database stops during the
 * upgrade. Turn the permission off afterwards. Test it first in a clone of the cluster,
 * another call with `restore = { clone_of = "<name>" }`.
 *
 * To move a database of the `rds-instance` module here, write the call with another
 * `name`, because the two live side by side for a while and the secret, the security
 * group and the subnet group carry it. The address changes, so the application changes
 * its URL. Write `engine_version` whole: the version of the instance, or a newer minor
 * one of the same major. Aurora gets each minor version from 1 to 3 months after RDS, so
 * turn `auto_minor_version_upgrade` of the instance off before, or wait if it already
 * runs one that Aurora does not have. Write its `username` and `database_name`, the
 * clients in `security_group`, and in `parameters` what its parameter group had. The
 * parameter group, the option group, the address and the history of the backups of the
 * instance do not come over, so keep it, or its final snapshot, while you may need them.
 * If something fails right after AWS creates the cluster, Terraform marks it to be
 * replaced, which would copy everything again: run
 * `terraform untaint 'module.<name>.aws_rds_cluster.this'` before the next apply, and
 * after a restore also raise `password.version`. There are two ways.
 *
 * By a snapshot, with the application stopped while the data is copied:
 *
 * 1. Stop the application and take a snapshot of the instance.
 * 2. Call this module with `restore = { snapshot = "<ARN of the snapshot>" }`, and
 *    apply.
 * 3. Apply again, which brings what the copy does not take.
 * 4. Point the application to the URL of the cluster, apply and start it.
 *
 * By a replica, with the application stopped for a few minutes. In PostgreSQL, the
 * `UNLOGGED` tables of the instance stay behind, and `replica_of` has the other limits of
 * AWS:
 *
 * 1. Call this module with `replica_of = module.database`, the subnets of the instance
 *    and one instance only, and apply. The copy takes hours for each TB, and the
 *    application stays on the instance.
 * 2. Wait for the lag of the replica to reach zero in CloudWatch:
 *    `RDSToAuroraPostgreSQLReplicaLag` in PostgreSQL, `AuroraBinlogReplicaLag` in
 *    MySQL.
 * 3. Stop the application and wait for the lag to reach zero again: what was not copied
 *    yet is lost in the promotion.
 * 4. Take the `replica_of` line out, point the application to the URL of the cluster
 *    and apply. The cluster is promoted, without being recreated, and gets a password
 *    of its own in the same apply. Start the application. If the promotion goes
 *    through and the change of password fails, Terraform does not try it again: raise
 *    `password.version` and apply.
 * 5. Add a second instance to the cluster, if you want one. Last, remove the source,
 *    the `rds-instance` database, in applies of its own: `deletion_protection = false`
 *    in its call in one, and the call out in the next. Never in the apply that
 *    promotes: Terraform deletes what left the code before it changes what depended on
 *    it, so the source would go before the cluster is promoted. Its deletion
 *    protection refuses that, unless it is already off.
 *
 * To delete the database, set `deletion_protection = false` in an apply, and only then
 * remove the module. The final snapshot stays behind. A replica goes the same way: the
 * provider promotes it to delete its last instance. A cluster stopped in the console
 * starts again by itself after 7 days, and until then nothing in it changes, not even an
 * instance added or taken out.
 *
 * To reach a private database from your machine:
 *
 * - CloudShell in the VPC, which has `psql`, with its security group in
 *   `security_group.client_security_group_ids`. It only reaches the internet through a
 *   NAT gateway.
 * - port forwarding through ECS Exec, with the Session Manager plugin and the
 *   `AWS-StartPortForwardingSessionToRemoteHost` document. The target is
 *   `ecs:<cluster>_<task>_<container runtime id>`, of a task with ECS Exec on and a
 *   task role with `ssmmessages`, whose container does not have a read-only file
 *   system.
 * - the Data API, with `data_api`, which needs no way into the VPC.
 * - Client VPN, which costs about US$ 73 a month.
 * - a public database, with public subnets, `publicly_accessible` and the address of
 *   your machine in `security_group.client_cidr_ipv4`.
 */

locals {
  # The identity of the stored password, and not var.password.version: if the secret is recreated, the cluster
  # gets the new password too. A change that fails halfway is not tried again (hashicorp/terraform-provider-aws#51854),
  # which the description of password answers: raise the number again.
  password_version = local.replica || local.managed_password ? null : parseint(substr(sha1(aws_secretsmanager_secret_version.password[0].version_id), 0, 7), 16)

  lifecycle_support = var.extended_support ? "open-source-rds-extended-support" : "open-source-rds-extended-support-disabled"

  # The parameter group of the previous version can only be deleted once the cluster has left it.
  apply_immediately = var.apply_immediately || var.allow_major_version_upgrade

  # Collecting holds a serverless instance above its minimum, so AWS recommends 2 ACUs or more, and AWS refuses
  # Database Insights of MySQL in these classes. A mode that the call writes applies anyway.
  insights_in_the_way = (
    (contains(values(local.instance_classes), "db.serverless") && try(var.capacity.min < 2, false))
    || (!local.postgresql && anytrue([for class in values(local.instance_classes) : can(regex("^db\\.(t3\\.|[a-z0-9]+\\.(micro|small)$)", class))]))
  )
  insights = var.database_insights == null ? false : var.database_insights.mode != null || !local.insights_in_the_way
}

resource "aws_rds_cluster" "this" {
  cluster_identifier = var.name

  engine                      = var.engine
  engine_version              = var.engine_version
  engine_lifecycle_support    = local.lifecycle_support
  allow_major_version_upgrade = var.allow_major_version_upgrade
  auto_minor_version_upgrade  = var.auto_minor_version_upgrade
  apply_immediately           = local.apply_immediately

  replication_source_identifier = local.replica ? var.replica_of.arn : null
  snapshot_identifier           = var.restore == null ? null : var.restore.snapshot

  # Only a cluster that is born empty creates a first database: a copy has the ones of its source, and AWS tells
  # their name, which the postcondition compares. "" and not null without one: a mocked provider would make up a
  # name, which the postcondition would refuse.
  database_name                 = var.restore == null && !local.replica && var.database_name != null ? var.database_name : ""
  master_username               = local.replica ? null : var.username
  master_password_wo            = local.replica ? null : local.password
  master_password_wo_version    = local.password_version
  manage_master_user_password   = local.managed_password ? true : null
  master_user_secret_kms_key_id = local.managed_password ? var.password.kms_key_arn : null

  iam_database_authentication_enabled = var.iam_authentication

  storage_encrypted = true
  # Written even when null: without the argument, Trivy takes it for a cluster without a key of its own.
  kms_key_id = var.encryption.kms_key_arn
  # Always written: without it, the cluster does not go back from I/O-Optimized
  # (hashicorp/terraform-provider-aws#39267 and #41825).
  storage_type = var.io_optimized ? "aurora-iopt1" : "aurora"

  db_subnet_group_name            = aws_db_subnet_group.this.name
  db_cluster_parameter_group_name = aws_rds_cluster_parameter_group.this.name
  vpc_security_group_ids          = concat(var.security_group_ids, aws_security_group.this[*].id)
  port                            = local.port
  enable_http_endpoint            = var.data_api

  backup_retention_period      = var.backup.retention_in_days
  preferred_backup_window      = var.backup.window
  preferred_maintenance_window = var.maintenance_window
  backtrack_window             = var.backtrack_hours * 3600
  copy_tags_to_snapshot        = true
  deletion_protection          = var.deletion_protection
  skip_final_snapshot          = !var.final_snapshot
  # Always set and never updated: a second cluster with this name must not find the snapshot of the first.
  final_snapshot_identifier = "${var.name}-final-${formatdate("YYYYMMDDhhmmss", plantimestamp())}"

  enabled_cloudwatch_logs_exports = local.log_types

  # Both always written, also when off, which is "standard" with the collection off: left out, the collection
  # leaves a difference in the plan when AWS turns it on.
  database_insights_mode                = local.insights ? coalesce(var.database_insights.mode, "standard") : "standard"
  performance_insights_enabled          = local.insights
  performance_insights_retention_period = local.insights ? coalesce(var.database_insights.retention_in_days, var.database_insights.mode == "advanced" ? 465 : 7) : null
  performance_insights_kms_key_id       = local.insights ? var.database_insights.kms_key_arn : null

  # A clone and a point in time are the same call of AWS: one copies only what changes, the other the whole data.
  dynamic "restore_to_point_in_time" {
    for_each = var.restore == null ? [] : var.restore.clone_of[*]

    content {
      source_cluster_identifier  = restore_to_point_in_time.value
      restore_type               = "copy-on-write"
      use_latest_restorable_time = true
    }
  }

  dynamic "restore_to_point_in_time" {
    for_each = var.restore == null ? [] : var.restore.point_in_time[*]

    content {
      source_cluster_identifier  = restore_to_point_in_time.value.source_name
      source_cluster_resource_id = restore_to_point_in_time.value.source_resource_id
      # Always written: the provider sends an empty type otherwise.
      restore_type               = "full-copy"
      restore_to_time            = restore_to_point_in_time.value.time
      use_latest_restorable_time = restore_to_point_in_time.value.time == null ? true : null
    }
  }

  dynamic "serverlessv2_scaling_configuration" {
    for_each = var.capacity[*]

    content {
      min_capacity = serverlessv2_scaling_configuration.value.min
      max_capacity = serverlessv2_scaling_configuration.value.max
      # Only with the pause: without it, the argument leaves a difference in every plan.
      seconds_until_auto_pause = serverlessv2_scaling_configuration.value.min == 0 ? coalesce(serverlessv2_scaling_configuration.value.pause_after, 300) : null
    }
  }

  tags = var.tags

  # Loading a large database takes hours, and the provider gives up after 2 and marks the cluster to be replaced.
  # Always the same value: Terraform keeps it in the state, and another one later would change the plan.
  timeouts {
    create = "24h"
  }

  # The cluster writes to the log groups of the module, and creates ones that never expire if it does not find them.
  depends_on = [aws_cloudwatch_log_group.this]

  lifecycle {
    ignore_changes = [
      # AWS does not change these, and Terraform would recreate the cluster. The postconditions refuse the change
      # instead, also when the difference came with a snapshot. availability_zones is one of them: AWS puts the
      # cluster in three zones, and the module never writes them.
      engine, master_username, database_name, storage_encrypted, kms_key_id, availability_zones,
      # These only count when the cluster is created.
      snapshot_identifier, restore_to_point_in_time, final_snapshot_identifier,
      # A global database made outside of the module is left alone.
      global_cluster_identifier,
      # The provider does not send it in a change (the check below warns of the difference).
      engine_lifecycle_support,
    ]

    precondition {
      condition     = aws_db_subnet_group.this.name == var.name
      error_message = "name cannot change, from \"${aws_db_subnet_group.this.name}\" to \"${var.name}\": the secret, the log groups and the endpoints of the cluster have it. Write name = \"${aws_db_subnet_group.this.name}\", or create another cluster."
    }

    postcondition {
      condition = var.restore == null ? true : (
        var.restore.snapshot != null ? self.snapshot_identifier == var.restore.snapshot : length(self.restore_to_point_in_time) == 1
      )
      error_message = "restore only counts when the cluster is created, and this one already exists. Create another one, with another name, and take restore out of here."
    }

    postcondition {
      condition     = self.engine == var.engine
      error_message = "engine cannot change, and this cluster has \"${self.engine}\". Write that, or create another cluster."
    }

    # A replica has the username of its source, which the validation of replica_of compares.
    postcondition {
      condition     = local.replica ? true : lower(self.master_username) == lower(var.username)
      error_message = "username cannot change, and this cluster has \"${self.master_username}\". Write that, or create another cluster."
    }

    postcondition {
      condition     = var.database_name == null ? true : lower(coalesce(self.database_name, var.database_name)) == lower(var.database_name)
      error_message = "database_name cannot change, and this cluster was created with \"${coalesce(self.database_name, "?")}\". Write that, and create the other one with SQL."
    }

    # Without the name, the PostgreSQL URLs would move to "postgres". A name that AWS reports by itself, for a
    # cluster created without one, is not missing from the call.
    postcondition {
      condition = var.database_name != null || local.replica || self.database_name == null ? true : contains(
        ["", local.postgresql ? "postgres" : ""], lower(self.database_name)
      )
      error_message = "database_name cannot be taken out: this cluster was created with \"${coalesce(self.database_name, "?")}\". Write database_name = \"${coalesce(self.database_name, "?")}\"."
    }

    # Nothing tells before AWS creates the cluster that its source is not encrypted, so the message of an open one
    # says how to drop it, which has no instance yet. A replica and a snapshot take a key then: AWS refuses it in
    # a clone or a point in time of such a source.
    postcondition {
      condition     = self.storage_encrypted && (var.encryption.kms_key_arn == null ? true : self.kms_key_id == var.encryption.kms_key_arn)
      error_message = self.storage_encrypted ? "encryption cannot change, and this cluster is encrypted with the key ${coalesce(self.kms_key_id, "that AWS manages")}. Write that key in encryption.kms_key_arn or take it out, or copy a snapshot with the new key and restore the copy into another cluster." : var.replica_of != null ? "encryption cannot change, and this cluster is not encrypted, as its source. To have it encrypted, write encryption.kms_key_arn and keep replica_of. First delete this cluster, which has no instance yet: aws rds modify-db-cluster --db-cluster-identifier ${var.name} --no-deletion-protection, then aws rds delete-db-cluster --db-cluster-identifier ${var.name} --skip-final-snapshot." : "encryption cannot change, and this cluster is not encrypted, as its source. To have it encrypted, restore a snapshot of the source with a key: write restore.snapshot and encryption.kms_key_arn, in the place of clone_of or point_in_time, because AWS refuses a key in a clone or a point in time of a source that is not encrypted. First delete this cluster, which has no instance yet: aws rds modify-db-cluster --db-cluster-identifier ${var.name} --no-deletion-protection, then aws rds delete-db-cluster --db-cluster-identifier ${var.name} --skip-final-snapshot."
    }

    # AWS never takes the serverless range back, and the provider would propose it in every plan
    # (hashicorp/terraform-provider-aws#32381).
    postcondition {
      condition     = var.capacity != null || length(self.serverlessv2_scaling_configuration) == 0
      error_message = "capacity cannot be taken out: AWS never takes the serverless range out of a cluster. Write it back, such as capacity = { min = 0.5, max = ${try(coalesce(self.serverlessv2_scaling_configuration[0].max_capacity, "4"), "4")} }, which has no effect nor cost without db.serverless instances."
    }

    # The provider ignores a change of the minimum from 1 or more to 0 (hashicorp/terraform-provider-aws#44468
    # and #40685).
    postcondition {
      condition     = var.capacity == null ? true : try(self.serverlessv2_scaling_configuration[0].min_capacity == var.capacity.min, false)
      error_message = "capacity.min cannot go from ${try(coalesce(self.serverlessv2_scaling_configuration[0].min_capacity, "?"), "?")} to ${try(var.capacity.min, "?")} in one apply: the provider ignores the change. Write capacity.min = 0.5, apply, and only then write ${try(var.capacity.min, "?")}."
    }

    # The provider ignores a version smaller than the running one in silence, and Aurora does not go back. A minor
    # version that AWS upgraded is left behind in the code, so only the major one counts.
    postcondition {
      condition = self.engine != var.engine ? true : try(
        tonumber(join(".", slice(split(".", self.engine_version_actual), 0, local.postgresql ? 1 : 2))) <= tonumber(local.major_version), true
      )
      error_message = "engine_version cannot go back to an older major version: this cluster runs ${try(coalesce(self.engine_version_actual, "a newer one"), "a newer one")}, and Aurora does not downgrade. Write engine_version = \"${try(join(".", slice(split(".", self.engine_version_actual), 0, local.postgresql ? 1 : 2)), "?")}\", or newer."
    }
  }
}

resource "aws_rds_cluster_instance" "this" {
  for_each = var.instances

  identifier         = "${var.name}-${each.key}"
  cluster_identifier = aws_rds_cluster.this.cluster_identifier
  # Without engine_version, which only the cluster has: with it, an upgrade gives an inconsistent plan
  # (hashicorp/terraform-provider-aws#31529).
  engine            = aws_rds_cluster.this.engine
  instance_class    = local.instance_classes[each.key]
  promotion_tier    = each.value.promotion_tier
  availability_zone = each.value.availability_zone

  db_subnet_group_name = aws_db_subnet_group.this.name
  publicly_accessible  = var.publicly_accessible
  ca_cert_identifier   = var.ca_certificate

  preferred_maintenance_window = each.value.maintenance_window == null ? var.maintenance_window : each.value.maintenance_window
  # An instance that does not upgrade by itself keeps the whole cluster from doing it, so both say the same.
  auto_minor_version_upgrade = var.auto_minor_version_upgrade
  apply_immediately          = local.apply_immediately

  # Only in the instances: written in the cluster too, every instance would differ in every plan
  # (hashicorp/terraform-provider-aws#43487).
  monitoring_interval = var.enhanced_monitoring == null ? 0 : var.enhanced_monitoring.interval
  monitoring_role_arn = one(aws_iam_role.monitoring[*].arn)

  # Without it, AWS refuses to delete the last instance of a cluster that still is a replica: with it, the
  # provider promotes the cluster first.
  force_destroy = true

  tags = var.tags

  # RDS checks what the role may do when the instance turns the metrics on.
  depends_on = [aws_iam_role_policy_attachment.monitoring]

  # The provider would recreate the instance to move it, which in a cluster of one deletes the only one.
  lifecycle {
    ignore_changes = [availability_zone]

    postcondition {
      condition     = each.value.availability_zone == null ? true : self.availability_zone == each.value.availability_zone
      error_message = "availability_zone cannot change, and the instance ${self.identifier} is in ${self.availability_zone}. Write that, or add an instance with another key in ${coalesce(each.value.availability_zone, "?")}, apply, and then take this one out."
    }
  }

  # As in the cluster: the provider gives up after 90 minutes.
  timeouts {
    create = "24h"
  }
}

resource "aws_rds_cluster_role_association" "this" {
  for_each = var.feature_role_arns

  db_cluster_identifier = aws_rds_cluster.this.cluster_identifier
  # MySQL has no features by name: the database takes the role that its parameter says.
  feature_name = local.postgresql ? each.key : null
  role_arn     = each.value
}

# A warning and not an error: AWS chooses the zone of an instance that does not say one, and may put all in one.
check "instances_in_one_zone" {
  assert {
    condition     = length(var.instances) < 2 ? true : length(distinct([for instance in aws_rds_cluster_instance.this : instance.availability_zone])) > 1
    error_message = "Every instance of the cluster is in the same availability zone, so a failure of it stops the database. To have one in another zone, add an instance with another key and its availability_zone in instances."
  }
}

# The provider does not send it in a change, a clone nor a point in time, so a difference, as in those copies, which
# AWS enrolls by itself, can only be told.
check "extended_support" {
  assert {
    condition     = aws_rds_cluster.this.engine_lifecycle_support == local.lifecycle_support
    error_message = "This cluster has ${aws_rds_cluster.this.engine_lifecycle_support} and extended_support asks for ${local.lifecycle_support}, which only counts when the cluster is created. To ask AWS for it: aws rds modify-db-cluster --db-cluster-identifier ${var.name} --engine-lifecycle-support ${local.lifecycle_support}${var.extended_support ? "" : " (AWS documents both that a cluster can leave and that an enrolled one cannot: if it stays enrolled, write extended_support = true)"}"
  }
}
