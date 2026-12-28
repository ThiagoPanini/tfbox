locals {
  postgresql = var.engine == "aurora-postgresql"

  # "17" of "17.12", "8.4" of "8.4.mysql_aurora.8.4.12".
  major_version = join(".", slice(split(".", var.engine_version), 0, local.postgresql ? 1 : 2))

  instance_classes = { for key, instance in var.instances : key => coalesce(instance.instance_class, var.instance_class) }

  replica = var.replica_of != null

  # Who keeps the password: RDS, the module, or the module of the source of a replica.
  managed_password = !local.replica && var.password.managed_by_rds
  password         = local.managed_password ? null : ephemeral.aws_secretsmanager_secret_version.password[0].secret_string

  port      = coalesce(var.port, local.postgresql ? 5432 : 3306)
  log_types = var.logs.types != null ? var.logs.types : local.postgresql ? ["postgresql"] : ["error"]
}
