/**
 * Creates an RDS database of any engine but Aurora, private and encrypted, with a
 * password that the module generates and keeps in a Secrets Manager secret, next to
 * the connection strings that each application reads. It also creates the subnet
 * group, the parameter group, the security group and its rules, the log groups and,
 * when asked, the option group, the role of the operating system metrics, the event
 * notifications, a copy of the backups in another region and the associations of the
 * roles of the engine. A read replica is another call of the module, which takes the
 * primary in `replica_of`.
 *
 * With an ECS service of this library, the database and the application are:
 *
 * ```hcl
 * module "database" {
 *   source = "git::https://github.com/ThiagoPanini/tfbox.git?ref=aws/rds-instance/vX.Y.Z"
 *
 *   name           = "orders"
 *   engine         = "postgres"
 *   engine_version = "17"
 *   instance_class = "db.t4g.micro"
 *   storage        = { size = 20 }
 *   database_name  = "orders"
 *   subnet_ids     = module.vpc.isolated_subnet_ids
 *
 *   security_group = {
 *     vpc_id                    = module.vpc.vpc_id
 *     client_security_group_ids = { api = module.api.security_group_id }
 *   }
 *
 *   connection_strings = {
 *     api = "postgresql+asyncpg://{username}:{password}@{host}:{port}/{database}"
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
 * By default, the database has no public address, refuses connections without TLS
 * except in Oracle and Db2, keeps 7 days of backup, refuses to be deleted and leaves a
 * final snapshot when it is, gets the minor upgrades by itself and no major one, grows
 * its disk up to twice the size, or what the engine takes, keeps its logs in
 * CloudWatch for 30 days and Database Insights for 7, which MySQL and MariaDB do not
 * have in `micro` and `small` classes, and is not enrolled in the paid Extended
 * Support. It takes from 6 to 10 minutes to create.
 *
 * The password of the main user is never in the code, the plan or the state. The
 * secret, `<name>-credentials`, has one key for each connection string and the ones
 * that AWS uses in the secrets of a database: `engine`, `host`, `port`, `username`,
 * `password`, `dbname` and `dbInstanceIdentifier`. To read it:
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
 *   primary. Not with `password.managed_by_rds`, where the module reads no secret.
 *
 * The application uses the main user. Another one, with less power, and other
 * databases are created with SQL, such as in a migration.
 *
 * To change the password, raise `password.version`. Open connections stay, and new
 * ones with the previous password fail until the tasks are replaced, which
 * `ecs_secrets` does in the same apply. Who reads the secret some other way does not
 * learn of the change.
 *
 * Nothing in the call recreates a database that exists. A change of `name`, `engine`,
 * `username`, `database_name`, `encryption` or `locale` is refused at the plan, and so
 * is taking `database_name` out. The message says what to write, or how to get another
 * database. To recreate it on purpose, use `terraform apply -replace`. Do not `import`
 * a database into this module, which would change its password.
 *
 * A change of class, of version or of the port, and turning the backups on or off,
 * restart or stop the database. The port changes at once, and the others wait for the
 * maintenance window, unless `apply_immediately` or an upgrade of major version
 * applies them.
 *
 * To upgrade the major version, take a snapshot, and write the new version and
 * `allow_major_version_upgrade` in the same change: the database stops during the
 * upgrade. Turn the permission off afterwards. Test it first in a copy created with
 * `restore`.
 *
 * To promote a replica, remove `replica_of` and write in the same change `engine`,
 * `engine_version`, `storage`, `database_name` and, if they are not the defaults,
 * `username`, `port` and `encryption` of the primary.
 *
 * To delete the database, set `deletion_protection = false` in an apply, and only then
 * remove the module. The final snapshot stays behind, with the option group that it
 * needs; a replica leaves neither. A database stopped in the console starts again by
 * itself after 7 days, and until then an apply that changes it fails.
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
 * - Client VPN, which costs about US$ 73 a month.
 * - a public database, with public subnets, `publicly_accessible` and the address of
 *   your machine in `security_group.client_cidr_ipv4`.
 *
 * The prices are on https://aws.amazon.com/rds/pricing/. A replica or a second zone
 * costs as another database, the secret is charged apart, and the final snapshot is
 * charged until someone deletes it.
 */

locals {
  # The identity of the stored password, and not var.password.version: if the secret is recreated, the database
  # gets the new password too.
  password_version = local.replica || local.managed_password ? null : parseint(substr(sha1(aws_secretsmanager_secret_version.password[0].version_id), 0, 7), 16)

  # Twice the size by default, up to what the engine takes, and none when that leaves less than the 10% that AWS
  # asks for.
  doubled  = min(local.storage.size * 2, local.storage_limit)
  max_size = coalesce(local.storage.max_size, local.doubled >= local.storage.size * 1.1 ? local.doubled : local.storage.size)

  # AWS refuses Database Insights in these classes, for these two engines.
  insights = var.database_insights != null && !(contains(["mysql", "mariadb"], local.product) && can(regex("^db\\.t[0-9][a-z]*\\.(micro|small)$", var.instance_class)))
}

resource "aws_db_instance" "this" {
  identifier = var.name

  replicate_source_db = local.replica ? var.replica_of.arn : null

  engine         = local.replica ? null : var.engine
  engine_version = var.engine_version
  engine_lifecycle_support = local.replica || !contains(["postgres", "mysql"], local.product) ? null : (
    var.extended_support ? "open-source-rds-extended-support" : "open-source-rds-extended-support-disabled"
  )
  license_model               = var.license_model
  allow_major_version_upgrade = var.allow_major_version_upgrade
  auto_minor_version_upgrade  = var.auto_minor_version_upgrade
  # The parameter group of the previous version can only be deleted once the instance has left it.
  apply_immediately = var.apply_immediately || var.allow_major_version_upgrade

  instance_class        = var.instance_class
  multi_az              = var.multi_az
  allocated_storage     = local.replica ? null : local.storage.size
  max_allocated_storage = local.max_size == local.storage.size ? null : local.max_size
  storage_type          = local.storage.type
  iops                  = local.storage.iops
  storage_throughput    = local.storage.throughput
  storage_encrypted     = var.encryption.enabled
  kms_key_id            = var.encryption.kms_key_arn

  # "" and not null without one: a mocked provider would make up a name, which the postcondition would refuse.
  db_name                  = local.replica || var.database_name != null ? var.database_name : ""
  character_set_name       = var.locale.character_set
  nchar_character_set_name = var.locale.national_character_set
  timezone                 = var.locale.timezone

  username                      = local.replica ? null : var.username
  password_wo                   = local.replica || local.managed_password ? null : local.password
  password_wo_version           = local.password_version
  manage_master_user_password   = local.managed_password ? true : null
  master_user_secret_kms_key_id = local.managed_password ? var.password.kms_key_arn : null

  iam_database_authentication_enabled = var.iam_authentication

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = concat(var.security_group_ids, aws_security_group.this[*].id)
  publicly_accessible    = var.publicly_accessible
  port                   = local.port
  ca_cert_identifier     = var.ca_certificate

  parameter_group_name = aws_db_parameter_group.this.name
  option_group_name    = one(aws_db_option_group.this[*].name)

  backup_retention_period = coalesce(var.backup.retention_in_days, local.replica ? 0 : 7)
  backup_window           = var.backup.window
  maintenance_window      = var.maintenance_window
  copy_tags_to_snapshot   = true
  deletion_protection     = var.deletion_protection
  # AWS does not take a final snapshot of a replica.
  skip_final_snapshot = local.replica || !var.final_snapshot
  # Always set and never updated: a second instance with this name must not find the snapshot of the first.
  final_snapshot_identifier = "${var.name}-final-${formatdate("YYYYMMDDhhmmss", plantimestamp())}"

  snapshot_identifier = var.restore == null ? null : var.restore.snapshot
  dynamic "restore_to_point_in_time" {
    for_each = var.restore == null ? [] : var.restore.point_in_time[*]

    content {
      source_db_instance_identifier            = restore_to_point_in_time.value.source_name
      source_db_instance_automated_backups_arn = restore_to_point_in_time.value.backup_arn
      restore_time                             = restore_to_point_in_time.value.time
      use_latest_restorable_time               = restore_to_point_in_time.value.time == null ? true : null
    }
  }

  enabled_cloudwatch_logs_exports = local.log_types

  performance_insights_enabled          = local.insights
  performance_insights_retention_period = local.insights ? coalesce(var.database_insights.retention_in_days, var.database_insights.mode == "advanced" ? 465 : 7) : null
  performance_insights_kms_key_id       = local.insights ? var.database_insights.kms_key_arn : null
  database_insights_mode                = local.insights ? var.database_insights.mode : null

  monitoring_interval = var.enhanced_monitoring == null ? 0 : var.enhanced_monitoring.interval
  monitoring_role_arn = one(aws_iam_role.monitoring[*].arn)

  tags = var.tags

  # The instance writes to the log groups of the module, and creates ones without retention if it does not find them.
  depends_on = [aws_cloudwatch_log_group.this, aws_iam_role_policy_attachment.monitoring]

  lifecycle {
    ignore_changes = [
      # AWS does not change these, and Terraform would recreate the database. The postconditions refuse the change instead,
      # also when the difference came with a snapshot or with the primary of a promoted replica.
      engine, username, db_name, storage_encrypted, kms_key_id, character_set_name, nchar_character_set_name, timezone,
      # These only count when the database is created.
      snapshot_identifier, restore_to_point_in_time, final_snapshot_identifier,
    ]

    precondition {
      condition     = aws_db_subnet_group.this.name == var.name
      error_message = "name cannot change, from \"${aws_db_subnet_group.this.name}\" to \"${var.name}\": the secret, the log groups and the endpoint of the database have it. Create another database, from a snapshot of this one with restore."
    }

    postcondition {
      condition = var.restore == null ? true : (
        var.restore.snapshot != null ? self.snapshot_identifier == var.restore.snapshot : length(self.restore_to_point_in_time) == 1
      )
      error_message = "restore only counts when the database is created, and this one already exists. Create another one, with another name, and take restore out of here."
    }

    postcondition {
      condition     = local.replica ? true : self.engine == var.engine
      error_message = "engine cannot change, and this database has \"${self.engine}\". Write that, or create another database."
    }

    # Regardless of case, because Oracle and Db2 return names in uppercase.
    postcondition {
      condition     = local.replica ? true : lower(self.username) == lower(var.username)
      error_message = "username cannot change, and this database has \"${self.username}\". Write that, or create another database."
    }

    postcondition {
      condition     = var.database_name == null ? true : lower(coalesce(self.db_name, var.database_name)) == lower(var.database_name)
      error_message = "database_name cannot change, and this database was created with \"${coalesce(self.db_name, "?")}\". Write that, and create the other one with SQL."
    }

    # Without the name, the PostgreSQL URLs would move to "postgres". A name that RDS reports by itself, for a
    # database created without one, is not missing from the call.
    postcondition {
      condition = var.database_name != null || local.replica || self.db_name == null ? true : contains(
        ["", lookup({ postgres = "postgres", oracle = "orcl" }, local.product, "")], lower(self.db_name)
      )
      error_message = "database_name cannot be taken out: this database was created with \"${coalesce(self.db_name, "?")}\". Write database_name = \"${coalesce(self.db_name, "?")}\"."
    }

    postcondition {
      condition     = self.storage_encrypted == var.encryption.enabled && (var.encryption.kms_key_arn == null ? true : self.kms_key_id == var.encryption.kms_key_arn)
      error_message = "encryption cannot change, and in this database enabled is ${self.storage_encrypted} and the key is ${coalesce(self.kms_key_id, "none")}. Write that, or copy a snapshot with the new key and restore the copy into another database."
    }

    postcondition {
      condition = alltrue([
        var.locale.character_set == null ? true : self.character_set_name == var.locale.character_set,
        var.locale.national_character_set == null ? true : self.nchar_character_set_name == var.locale.national_character_set,
        var.locale.timezone == null ? true : self.timezone == var.locale.timezone,
      ])
      error_message = "locale cannot change after the database is created. Write what this one has, or create another database."
    }
  }
}

resource "aws_db_instance_role_association" "this" {
  for_each = var.feature_role_arns

  db_instance_identifier = aws_db_instance.this.identifier
  feature_name           = each.key
  role_arn               = each.value
}

resource "aws_db_instance_automated_backups_replication" "this" {
  count = var.backup.copy == null ? 0 : 1

  region                 = var.backup.copy.region
  source_db_instance_arn = aws_db_instance.this.arn
  kms_key_id             = var.backup.copy.kms_key_arn
  retention_period       = var.backup.copy.retention_in_days
}

resource "aws_db_event_subscription" "this" {
  count = var.events == null ? 0 : 1

  name             = var.name
  sns_topic        = var.events.sns_topic_arn
  source_type      = "db-instance"
  source_ids       = [aws_db_instance.this.identifier]
  event_categories = var.events.categories
  tags             = var.tags
}
