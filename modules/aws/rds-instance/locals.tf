locals {
  replica = var.replica_of != null
  # The last value of each one is never used, because the validations refuse a call without them. It is
  # there for tflint, which evaluates the module with the defaults.
  engine  = local.replica ? var.replica_of.engine : coalesce(var.engine, "postgres")
  version = coalesce(var.engine_version, local.replica ? var.replica_of.engine_version : "17")

  # What comes before the edition: postgres, mysql, mariadb, sqlserver, oracle or db2.
  product = split("-", local.engine)[0]

  # The largest disk that AWS takes, in GiB.
  storage_limit = local.product == "sqlserver" ? 16384 : 65536

  # "17" of "17.6", "8.4" of "8.4.7", "16.00" of "16.00.4215.2.v1", "19" of "19.0.0.0.ru-2026-10.rur-2026-10.r1".
  major_version = join(".", slice(split(".", local.version), 0, contains(["postgres", "oracle"], local.product) ? 1 : 2))

  # Who keeps the password: RDS, the module, or the module of the primary.
  managed_password = !local.replica && var.password.managed_by_rds
  password         = local.managed_password ? null : ephemeral.aws_secretsmanager_secret_version.password[0].secret_string

  database_name = local.replica ? var.replica_of.database_name : var.database_name

  port    = coalesce(var.port, local.replica ? var.replica_of.port : { postgres = 5432, mysql = 3306, mariadb = 3306, sqlserver = 1433, oracle = 1521, db2 = 50000 }[local.product])
  storage = local.replica && var.storage == null ? var.replica_of.storage : var.storage

  log_types = var.logs.types != null ? var.logs.types : {
    postgres  = ["postgresql", "upgrade"]
    mysql     = ["error"]
    mariadb   = ["error"]
    sqlserver = ["error"]
    oracle    = ["alert"]
    db2       = ["diag.log", "notify.log"]
  }[local.product]
}
