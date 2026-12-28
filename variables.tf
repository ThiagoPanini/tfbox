variable "name" {
  description = "Identifier of the database, from 1 to 63 lowercase letters, digits and hyphens, starting with a letter, or up to 53 with `enhanced_monitoring`. The name of everything else that the module creates starts with it, so it cannot change after the database exists: to have another name, create another database from a snapshot of this one with `restore`."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9]*(-[a-z0-9]+)*$", var.name)) && length(var.name) <= 63
    error_message = "name must have from 1 to 63 lowercase letters, digits and hyphens, start with a letter, and not end with a hyphen or have two in a row."
  }

  validation {
    condition     = var.enhanced_monitoring == null ? true : length(var.name) <= 53
    error_message = "name must have up to 53 characters with enhanced_monitoring, because the role is \"<name>-monitoring\"."
  }
}

variable "engine" {
  description = "Engine of the database: `postgres`, `mysql`, `mariadb`, `sqlserver-ee`, `sqlserver-se`, `sqlserver-web`, `sqlserver-ex`, `oracle-ee`, `oracle-ee-cdb`, `oracle-se2`, `oracle-se2-cdb`, `db2-se`, `db2-ae` or `db2-ce`. Required, except with `replica_of`, when it comes from the primary. It cannot change."
  type        = string
  default     = null

  validation {
    condition     = (var.engine == null) == (var.replica_of != null)
    error_message = "engine is required, except with replica_of, when it comes from the primary."
  }

  validation {
    condition = var.engine == null ? true : contains([
      "postgres", "mysql", "mariadb",
      "sqlserver-ee", "sqlserver-se", "sqlserver-web", "sqlserver-ex",
      "oracle-ee", "oracle-ee-cdb", "oracle-se2", "oracle-se2-cdb",
      "db2-se", "db2-ae", "db2-ce",
    ], var.engine)
    error_message = "engine must be postgres, mysql, mariadb, sqlserver-ee, sqlserver-se, sqlserver-web, sqlserver-ex, oracle-ee, oracle-ee-cdb, oracle-se2, oracle-se2-cdb, db2-se, db2-ae or db2-ce."
  }
}

variable "engine_version" {
  description = "Major version of the engine, such as `17` for PostgreSQL, `8.4` for MySQL, `11.8` for MariaDB, `16.00` for SQL Server, `19` for Oracle and `12.1` for Db2: AWS upgrades the minor one by itself. The whole version, such as `17.6`, is only accepted with `allow_major_version_upgrade`, for an upgrade, or without `auto_minor_version_upgrade`, to stay in it. Required, except with `replica_of`."
  type        = string
  default     = null

  validation {
    condition     = var.replica_of != null || var.engine_version != null
    error_message = "engine_version is required, except with replica_of."
  }

  validation {
    condition = var.engine_version == null || !var.auto_minor_version_upgrade || var.allow_major_version_upgrade ? true : can(regex({
      postgres = "^[0-9]+$", oracle = "^[0-9]+$", sqlserver = "^[0-9]+\\.00$", mysql = "^[0-9]+\\.[0-9]+$", mariadb = "^[0-9]+\\.[0-9]+$", db2 = "^[0-9]+\\.[0-9]+$"
    }[local.product], var.engine_version))
    error_message = "engine_version must be only the major version, such as 17 for postgres, 8.4 for mysql, 11.8 for mariadb, 16.00 for SQL Server, 19 for Oracle and 12.1 for Db2: AWS upgrades the minor one by itself. The whole version is only accepted with allow_major_version_upgrade, for the upgrade, or without auto_minor_version_upgrade, to stay in it."
  }

  validation {
    condition = var.engine_version == null || (var.auto_minor_version_upgrade && !var.allow_major_version_upgrade) ? true : can(regex({
      postgres = "^[0-9]+(\\.[0-9]+)?$", oracle = "^[0-9]+(\\..+)?$", sqlserver = "^[0-9]+\\.00(\\..+)?$", mysql = "^[0-9]+\\.[0-9]+(\\..+)?$", mariadb = "^[0-9]+\\.[0-9]+(\\..+)?$", db2 = "^[0-9]+\\.[0-9]+(\\..+)?$"
    }[local.product], var.engine_version))
    error_message = "engine_version must be a version in the format of the engine, such as 17.6 for postgres and 16.00.4215.2.v1 for SQL Server."
  }
}

variable "instance_class" {
  description = "Class of the instance, such as `db.t4g.micro`. `db.t4g` and the other Graviton classes only run PostgreSQL, MySQL and MariaDB, and `db.t3.micro` runs neither Oracle nor Db2. A change restarts the database, and waits for the maintenance window unless `apply_immediately` is set."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^db\\.[a-z0-9]+\\.[a-z0-9.-]+$", var.instance_class))
    error_message = "instance_class must be a class of RDS, such as db.t4g.micro."
  }
}

variable "storage" {
  description = <<-EOT
    Disk of the database. Required, except with `replica_of`, when it comes from the primary.

    - `size`: in GiB, from 20, or 100 with `io1` and `io2`, to 65536, or 16384 in SQL Server. The disk never shrinks, and AWS accepts only four changes of it in 24 hours.
    - `max_size`: GiB up to which AWS grows the disk by itself. The same as `size` turns the growth off, and any other value must be at least 10% more, up to the maximum of `size`. By default, twice `size`, up to that maximum, or no growth when the maximum leaves less than 10%.
    - `type`: `gp3`, `gp2`, `io2` or `io1`. `gp3` by default.
    - `iops`: required with `io1` and `io2`. With `gp3`, only from 400 GiB on, from 200 in Oracle, or in any size in SQL Server: below that, AWS gives 3000.
    - `throughput`: in MiB/s, only with `gp3`, from the same sizes as `iops`: below them, AWS gives 125.
  EOT
  type = object({
    size       = number
    max_size   = optional(number)
    type       = optional(string, "gp3")
    iops       = optional(number)
    throughput = optional(number)
  })
  default = null

  validation {
    condition     = var.replica_of != null || var.storage != null
    error_message = "storage is required, except with replica_of."
  }

  validation {
    condition     = var.storage == null ? true : contains(["gp3", "gp2", "io2", "io1"], var.storage.type)
    error_message = "storage.type must be gp3, gp2, io2 or io1."
  }

  validation {
    condition     = var.storage == null ? true : try(var.storage.size >= (startswith(var.storage.type, "io") ? 100 : 20) && var.storage.size <= local.storage_limit, false)
    error_message = "storage.size must be from 20 to 65536 GiB, or from 100 with io1 and io2. In SQL Server, up to 16384."
  }

  validation {
    condition     = var.storage == null ? true : var.storage.max_size == null ? true : try(var.storage.max_size == var.storage.size || var.storage.max_size >= var.storage.size * 1.1, false)
    error_message = "storage.max_size must be the same as storage.size, which turns the growth off, or at least 10% more."
  }

  validation {
    condition     = var.storage == null ? true : try(var.storage.max_size <= local.storage_limit, true)
    error_message = "storage.max_size must be up to 65536 GiB, or up to 16384 in SQL Server."
  }

  validation {
    condition     = var.storage == null ? true : startswith(var.storage.type, "io") == (var.storage.iops != null) || var.storage.type == "gp3"
    error_message = "storage.iops is required with io1 and io2, and does not exist with gp2."
  }

  validation {
    condition = var.storage == null ? true : var.storage.type != "gp3" || (var.storage.iops == null && var.storage.throughput == null) ? true : (
      local.product == "sqlserver" || try(var.storage.size >= (local.product == "oracle" ? 200 : 400), false)
    )
    error_message = "storage.iops and storage.throughput can only be chosen from 400 GiB on with gp3, or from 200 in Oracle. Below that, AWS gives 3000 IOPS and 125 MiB/s."
  }

  validation {
    condition     = var.storage == null ? true : var.storage.throughput == null || var.storage.type == "gp3"
    error_message = "storage.throughput only exists with gp3."
  }
}

variable "database_name" {
  description = "First database, created with the instance, starting with a letter, with up to 63 letters, digits and underscores, or up to 8 letters and digits in Oracle and Db2. Without it, PostgreSQL has `postgres`, Oracle has `ORCL`, and MySQL, MariaDB and Db2 start with no database. SQL Server has no such option: create the database after connecting. It cannot change, nor be taken out: a restored or promoted database keeps the one of its source, which the call writes. On a database that was created without it, and for which AWS reports no name, writing it later only names the database in the connection strings and in the secret: create it with SQL. A replica has the databases of the primary. Other databases, like other users, are created with SQL."
  type        = string
  default     = null

  validation {
    condition     = var.database_name == null || var.replica_of == null
    error_message = "database_name cannot be combined with replica_of: a replica has the databases of the primary."
  }

  validation {
    condition     = var.database_name == null || local.product != "sqlserver"
    error_message = "database_name does not exist in SQL Server: create the database after connecting."
  }

  validation {
    condition     = var.database_name == null ? true : can(regex(contains(["oracle", "db2"], local.product) ? "^[A-Za-z][A-Za-z0-9]{0,7}$" : "^[A-Za-z][A-Za-z0-9_]{0,62}$", var.database_name))
    error_message = "database_name must start with a letter and have up to 63 letters, digits and underscores, or up to 8 letters and digits in Oracle and Db2."
  }
}

variable "username" {
  description = "Main user of the database, starting with a letter, with up to 16 letters, digits and underscores. It cannot change. Security Hub reports `admin` and `postgres`."
  type        = string
  default     = "dbadmin"
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z][A-Za-z0-9_]{0,15}$", var.username))
    error_message = "username must start with a letter and have up to 16 letters, digits and underscores."
  }
}

variable "port" {
  description = "Port of the database, from 1150 to 65535. By default, the one of the engine: 5432 for PostgreSQL, 3306 for MySQL and MariaDB, 1433 for SQL Server, 1521 for Oracle and 50000 for Db2. SQL Server also refuses 1234, 1434, 3260, 3343, 3389, 47001 and from 49152 to 49156. A change restarts the database at once, outside the maintenance window."
  type        = number
  default     = null

  validation {
    condition     = var.port == null ? true : var.port >= 1150 && var.port <= 65535
    error_message = "port must be from 1150 to 65535."
  }
}

variable "multi_az" {
  description = "Whether AWS keeps a standby copy in another availability zone, which takes over if the primary one fails. It serves no reads, and costs as another database. SQL Server Express does not have it, and SQL Server Web only from 16.00.4215.2 on."
  type        = bool
  default     = false
  nullable    = false
}

variable "replica_of" {
  description = <<-EOT
    Database of this module to replicate, passed whole: `replica_of = module.database`. It cannot be a replica itself: pass the primary. The replica takes from it the engine, the version, the port, the database, the disk and the password, and keeps a secret of its own, with its own address. A replica costs as another database.

    Only PostgreSQL, MySQL, MariaDB, SQL Server Enterprise, Oracle Enterprise and Db2 Standard and Advanced have replicas, and the primary must have backups on and a password of the module, without `password.managed_by_rds`. In Oracle, the replica opens for reads and requires the Active Data Guard license. The class needs 2 vCPUs in Oracle and 4 in SQL Server.

    For a replica in another region, pass the provider of that region in `providers` of the module call, and `encryption.kms_key_arn` with a key of that region, which AWS requires.

    In a major upgrade, PostgreSQL upgrades the replicas of the same region with the primary. In MySQL and MariaDB, upgrade the replica first, with `engine_version` and `allow_major_version_upgrade` in its own call.

    Removing `replica_of` promotes the replica to a database of its own, without recreating it: it gets a password of its own and 7 days of backup. In the same change, write `engine`, `engine_version`, `storage`, `database_name` and, if they are not the defaults, `username`, `port` and `encryption` of the primary. A wrong `username` is refused, and a wrong `port` changes it and restarts the database.

    Only these attributes are read from what is passed:

    - `arn`, `engine`, `engine_version`, `port` and `database_name`: of the primary.
    - `secret_arn` and `password_version_id`: the secret where the replica reads the password of the primary.
    - `storage`: the disk of the primary.
  EOT
  type = object({
    arn                 = string
    engine              = string
    engine_version      = string
    port                = number
    database_name       = string
    secret_arn          = string
    password_version_id = string
    storage = object({
      size       = number
      max_size   = optional(number)
      type       = optional(string, "gp3")
      iops       = optional(number)
      throughput = optional(number)
    })
  })
  default = null

  validation {
    condition     = var.replica_of == null || var.restore == null
    error_message = "replica_of cannot be combined with restore."
  }

  validation {
    condition     = var.replica_of == null ? true : var.replica_of.secret_arn != null && var.replica_of.password_version_id != null
    error_message = "replica_of must be a database whose password is not managed by RDS: AWS refuses the replica, or its secret would have the previous password after each rotation."
  }

  validation {
    condition     = var.replica_of == null ? true : contains(["postgres", "mysql", "mariadb", "sqlserver-ee", "oracle-ee", "oracle-ee-cdb", "db2-se", "db2-ae"], var.replica_of.engine)
    error_message = "replica_of must be a database of an engine with read replicas: postgres, mysql, mariadb, sqlserver-ee, oracle-ee, oracle-ee-cdb, db2-se or db2-ae."
  }
}

variable "encryption" {
  description = <<-EOT
    Encryption at rest of the disk, the backups and the replicas, on by default. It cannot change after the database is created: to change the key, copy a snapshot with the new one and restore the copy into another database.

    - `enabled`: whether the database is encrypted. `true` by default.
    - `kms_key_arn`: ARN of a KMS key of yours. By default, the key that AWS manages for RDS. Required for a replica in another region.
  EOT
  type = object({
    enabled     = optional(bool, true)
    kms_key_arn = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.encryption.kms_key_arn == null ? true : can(regex("^arn:[^:]+:kms:[^:]+:[0-9]{12}:key/", var.encryption.kms_key_arn))
    error_message = "encryption.kms_key_arn must be the ARN of a KMS key, and not its ID or an alias."
  }

  validation {
    condition     = var.encryption.kms_key_arn == null || var.encryption.enabled
    error_message = "encryption.kms_key_arn requires encryption.enabled."
  }

  validation {
    condition     = var.encryption.kms_key_arn == null || var.restore == null
    error_message = "encryption.kms_key_arn cannot be combined with restore: the database keeps the key of the one it came from. To change it, copy the snapshot with the new key and restore the copy."
  }
}

variable "restore" {
  description = <<-EOT
    Creates the database from a backup, with exactly one of the two attributes. It only counts when the database is created: taking it out later keeps the database, and adding it to a database that exists is refused. The new database has the main user, the first database and the encryption of the source: write `username` and `database_name` as they are there, and `encryption = { enabled = false }` if it is not encrypted. It keeps the key of the source, so `encryption.kms_key_arn` is refused with `restore`: to change the key, copy the snapshot with the new one and restore the copy.

    - `snapshot`: name or ARN of a snapshot.
    - `point_in_time`: a past instant of another database, with exactly one of `source_name`, its identifier, or `backup_arn`, the ARN of its automated backups. `time` is the instant in UTC, such as `2026-12-27T10:00:00Z`, or the latest restorable one when left out.

    A restore to a point in time does not take the size of the disk, the backups, the windows nor Database Insights: apply a second time to have them.
  EOT
  type = object({
    snapshot = optional(string)
    point_in_time = optional(object({
      source_name = optional(string)
      backup_arn  = optional(string)
      time        = optional(string)
    }))
  })
  default = null

  validation {
    condition     = var.restore == null ? true : (var.restore.snapshot != null) != (var.restore.point_in_time != null)
    error_message = "restore must have exactly one of snapshot and point_in_time."
  }

  validation {
    condition     = var.restore == null ? true : var.restore.point_in_time == null ? true : (var.restore.point_in_time.source_name != null) != (var.restore.point_in_time.backup_arn != null)
    error_message = "restore.point_in_time must have exactly one of source_name and backup_arn."
  }
}

variable "license_model" {
  description = "License of the engine, in SQL Server, Oracle and Db2. SQL Server: `license-included`. Oracle: `bring-your-own-license` or, only in SE2, `license-included`. Db2: `bring-your-own-license`, its default, or `marketplace-license`, which asks for a subscription in AWS Marketplace first and does not exist in `db2-ce`. With a license of your own, Db2 also needs `rds.ibm_customer_id` and `rds.ibm_site_id` in `parameters` when it is created."
  type        = string
  default     = null
}

variable "locale" {
  description = <<-EOT
    Character sets and time zone, in the engines that have them. They cannot change after the database is created.

    - `character_set`: character set of Oracle, or collation of SQL Server.
    - `national_character_set`: national character set of Oracle.
    - `timezone`: time zone of SQL Server.
  EOT
  type = object({
    character_set          = optional(string)
    national_character_set = optional(string)
    timezone               = optional(string)
  })
  default  = {}
  nullable = false
}

variable "ca_certificate" {
  description = "Certificate authority of the certificate of the server, such as `rds-ca-rsa2048-g1`, `rds-ca-rsa4096-g1` or `rds-ca-ecc384-g1`. By default, the one of the region. A client that checks the certificate needs a bundle that has this authority."
  type        = string
  default     = null
}

variable "feature_role_arns" {
  description = "IAM roles that the database takes on to reach other services, by the name of the feature: `s3Import`, `s3Export` and `Lambda` in PostgreSQL, and `S3_INTEGRATION` in SQL Server, Oracle and Db2. MySQL and MariaDB have none, and a database takes up to five. The native backup of SQL Server does not use this: its role goes in the `IAM_ROLE_ARN` setting of the `SQLSERVER_BACKUP_RESTORE` option, in `options`."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "password" {
  description = <<-EOT
    Password of the main user, which the module generates and keeps in the secret `<name>-credentials`, without it passing through the code, the state or the plan.

    - `version`: raise it to change the password. The database and the secret get the new one in the same apply: open connections stay, and new ones with the previous password fail until the clients read the new one. If a change fails halfway, Terraform does not try it again: raise the number again.
    - `kms_key_arn`: KMS key of the secret. By default, the one that AWS manages for Secrets Manager.
    - `managed_by_rds`: hands the password to RDS, which keeps it in a secret of its own and changes it every 7 days. The module then creates no secret, refuses `connection_strings`, and the database cannot have a replica. `false` by default.
  EOT
  type = object({
    version        = optional(number, 1)
    kms_key_arn    = optional(string)
    managed_by_rds = optional(bool, false)
  })
  default  = {}
  nullable = false

  validation {
    condition     = !var.password.managed_by_rds || var.password.version == 1
    error_message = "password.version cannot be combined with password.managed_by_rds: RDS changes the password by itself."
  }

  validation {
    condition     = !var.password.managed_by_rds || var.replica_of == null
    error_message = "password.managed_by_rds cannot be combined with replica_of: a replica has the password of the primary."
  }
}

variable "connection_strings" {
  description = <<-EOT
    Connection strings of the database, as a map of name to template, each one written to the secret under its name and in `ecs_secrets`. A template takes `{username}`, `{password}`, `{host}`, `{port}` and `{database}`, and any other text between braces is refused, so percent-encode a brace in a URL, as in `?ssl=%7B%22rejectUnauthorized%22%3Afalse%7D`. The password is only letters and digits, so it needs no escaping.

    TLS is required by default, and each driver asks for it in its own way:

    - SQLAlchemy with asyncpg: `postgresql+asyncpg://{username}:{password}@{host}:{port}/{database}`, without a query. Encrypts and does not check the certificate. `?sslmode=` breaks the driver.
    - psycopg and others over libpq: `postgresql://{username}:{password}@{host}:{port}/{database}`. Encrypts and does not check the certificate.
    - node-postgres: `postgres://{username}:{password}@{host}:{port}/{database}?sslmode=no-verify`. Encrypts and does not check the certificate. Without it, the connection fails; with `require`, it checks it and needs the certificate.
    - Prisma 7: the same as node-postgres. Without `no-verify`, it checks the certificate and fails with `P1010` if it is missing.
    - SQLAlchemy with PyMySQL 1.2 or later: `mysql+pymysql://{username}:{password}@{host}:{port}/{database}`, without a query. Encrypts and does not check the certificate. Before 1.2, the connection fails.
    - SQLAlchemy with asyncmy: `mysql+asyncmy://{username}:{password}@{host}:{port}/{database}?ssl_ca=<path to global-bundle.pem>`. Encrypts and checks the certificate. Without it, the connection fails.
    - SQLAlchemy with aiomysql: no URL turns TLS on. The application passes an `SSLContext` in `connect_args`.
    - mysql2, of Node: `mysql://{username}:{password}@{host}:{port}/{database}?ssl=Amazon%20RDS`. Encrypts and checks the certificate, with the ones that the driver has. Without it, the connection fails.
    - go-sql-driver: `{username}:{password}@tcp({host}:{port})/{database}?tls=skip-verify`. Encrypts and does not check the certificate. Without it, the connection fails.

    To check the certificate, the image of the application carries [`global-bundle.pem`](https://truststore.pki.rds.amazonaws.com/global/global-bundle.pem), with `PGSSLMODE=verify-full` and `PGSSLROOTCERT` in libpq and asyncpg, or `NODE_EXTRA_CA_CERTS` in Node.
  EOT
  type        = map(string)
  default     = {}
  nullable    = false

  validation {
    condition     = length(var.connection_strings) == 0 || !var.password.managed_by_rds
    error_message = "connection_strings cannot be combined with password.managed_by_rds: they would have the previous password after each rotation."
  }

  validation {
    condition     = alltrue([for template in values(var.connection_strings) : length(setsubtract(regexall("\\{[^{}]*\\}", template), ["{username}", "{password}", "{host}", "{port}", "{database}"])) == 0])
    error_message = "connection_strings[*] can only have these between braces: {username}, {password}, {host}, {port} and {database}."
  }

  validation {
    condition     = length(setintersection(keys(var.connection_strings), ["engine", "host", "port", "username", "password", "dbname", "dbInstanceIdentifier"])) == 0
    error_message = "connection_strings cannot have the names engine, host, port, username, password, dbname and dbInstanceIdentifier, which the secret already has."
  }

  validation {
    condition     = local.product == "postgres" || !anytrue([for template in values(var.connection_strings) : strcontains(template, "{database}")]) || try(local.replica ? var.replica_of.database_name : var.database_name, null) != null
    error_message = "connection_strings[*] can only have {database} when database_name is set, except in postgres."
  }
}

variable "iam_authentication" {
  description = "Whether the database takes IAM logins, in PostgreSQL, MySQL and MariaDB. The `rds-db:connect` policy of who logs in takes the `resource_id` output. It needs from 300 to 1000 MiB of memory. In PostgreSQL, a user that gets the `rds_iam` role only logs in with IAM, even the main one."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.iam_authentication || contains(["postgres", "mysql", "mariadb"], local.product)
    error_message = "iam_authentication only exists in postgres, mysql and mariadb."
  }
}

variable "require_tls" {
  description = "Whether the database refuses connections without TLS. It does nothing in Oracle and Db2. In Oracle, add the `SSL` option, which listens on a second port, or require its native encryption with the `SQLNET.ENCRYPTION_SERVER = REQUIRED` setting. In Db2, set in `parameters`, both with `apply_method = \"pending-reboot\"`, `db2comm` to `SSL` and `ssl_svcename` to a port other than `port`. That port is the one that the connection strings write, in the place of `{port}`, and `security_group` does not open it: use a group of your own in `security_group_ids`. In SQL Server, a change of it needs a reboot by hand."
  type        = bool
  default     = true
  nullable    = false
}

variable "subnet_ids" {
  description = "Subnets of the database, from 2 to 20, in two availability zones or more, such as the `isolated_subnet_ids` of the `vpc` module."
  type        = list(string)
  nullable    = false

  validation {
    condition     = length(var.subnet_ids) >= 2 && length(var.subnet_ids) <= 20
    error_message = "subnet_ids must have from 2 to 20 subnets, in at least two availability zones."
  }
}

variable "security_group" {
  description = <<-EOT
    Security group of the database, `<name>-rds`, which the module creates and who connects to it. Set this, `security_group_ids` or both.

    - `vpc_id`: VPC of the subnets.
    - `client_security_group_ids`: security groups of who connects, by any name. The module writes the rules of both sides, only on the port of the database: the inbound one here and the outbound one in the group of the client.
    - `client_cidr_ipv4`: ranges of addresses that connect, such as `10.20.0.0/16` of a network linked to the VPC, by any name. The module writes only the inbound rule. A `/0` prefix, as in `0.0.0.0/0`, is refused.
  EOT
  type = object({
    vpc_id                    = string
    client_security_group_ids = optional(map(string), {})
    client_cidr_ipv4          = optional(map(string), {})
  })
  default = null

  validation {
    condition     = var.security_group == null ? true : !anytrue([for range in values(var.security_group.client_cidr_ipv4) : !can(cidrnetmask(range))])
    error_message = "security_group.client_cidr_ipv4[*] must be a range of IPv4 addresses, such as 10.0.0.0/16."
  }

  validation {
    condition     = var.security_group == null ? true : !anytrue([for range in values(var.security_group.client_cidr_ipv4) : try(cidrnetmask(range) == "0.0.0.0", false)])
    error_message = "security_group.client_cidr_ipv4[*] cannot have a /0 prefix, as 0.0.0.0/0, which opens the database to the internet."
  }
}

variable "security_group_ids" {
  description = "IDs of security groups that already exist, to add to the database. At least one is required without `security_group`: with none, RDS would use the default group of the VPC."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = length(var.security_group_ids) >= 1 || var.security_group != null
    error_message = "security_group_ids must have at least one security group, unless security_group is set. Without any, RDS would use the default group of the VPC."
  }
}

variable "publicly_accessible" {
  description = "Whether the database has a public address. It also needs public subnets and a rule that lets the client in, such as `security_group.client_cidr_ipv4` with its address."
  type        = bool
  default     = false
  nullable    = false
}

variable "parameters" {
  description = <<-EOT
    Parameters of the engine, by their AWS names, in a parameter group of the database. Write booleans as `1` and `0`, not `on` and `off`, and do not write the default value of AWS, which can leave a difference in every plan. A change of parameters and of the database in the same apply can fail with `InvalidDBInstanceState`: apply again. Each value is an object:

    - `value`: value of the parameter.
    - `apply_method`: `immediate` or `pending-reboot`. `immediate` by default. A static parameter needs `pending-reboot`, or the apply fails, and only takes effect after a reboot by hand. In SQL Server, a dynamic parameter only takes `immediate`.
  EOT
  type = map(object({
    value        = string
    apply_method = optional(string, "immediate")
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for name in keys(var.parameters) : name == lower(name)])
    error_message = "parameters must have names in lowercase, as AWS returns them."
  }

  validation {
    condition     = alltrue([for parameter in values(var.parameters) : contains(["immediate", "pending-reboot"], parameter.apply_method)])
    error_message = "parameters[*].apply_method must be immediate or pending-reboot."
  }
}

variable "options" {
  description = <<-EOT
    Options of the engine, in an option group of the database, such as the `MARIADB_AUDIT_PLUGIN` of MySQL and MariaDB, or the ones of Oracle and SQL Server. PostgreSQL has none. Changes apply at once, even without `apply_immediately`. To take out the last option, write `{}`, which keeps an empty group: AWS does not take a group out of a database, so going back to `null` fails. Oracle never takes `TDE` and `Timezone` out of a group.

    With options and `final_snapshot = false`, a major upgrade can fail at the end, because the automated backups hold the group of the previous version: turn `final_snapshot` on in an apply before the upgrade. The group stays behind after the database when `final_snapshot` is on, because the snapshot needs it, and a region takes 20 of them. The group of a replica, which has no final snapshot, goes with it.

    Each value is an object:

    - `version`: version of the option.
    - `port`: port of an option that listens on its own, such as `SSL`.
    - `security_group_ids`: security groups of an option that listens on its own.
    - `settings`: settings of the option, by name.
  EOT
  type = map(object({
    version            = optional(string)
    port               = optional(number)
    security_group_ids = optional(list(string))
    settings           = optional(map(string), {})
  }))
  default = null

  validation {
    condition     = var.options == null || local.product != "postgres"
    error_message = "options do not exist in postgres."
  }
}

variable "backup" {
  description = <<-EOT
    Automated backups of the database, which also allow a restore to a point in time.

    - `retention_in_days`: from 0, which turns them off, to 35. 7 by default, and 0 in a replica. Turning them on or off restarts the database.
    - `window`: daily time of the backup, in UTC, such as `04:00-04:30`. AWS chooses when left out.
    - `copy`: copy of the backups to another region, with `region`, `kms_key_arn`, the KMS key of that region, and `retention_in_days`, 7 by default. It needs backups in this region.
  EOT
  type = object({
    retention_in_days = optional(number)
    window            = optional(string)
    copy = optional(object({
      region            = string
      kms_key_arn       = string
      retention_in_days = optional(number, 7)
    }))
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.backup.retention_in_days == null ? true : var.backup.retention_in_days >= 0 && var.backup.retention_in_days <= 35
    error_message = "backup.retention_in_days must be from 0, which turns the backups off, to 35."
  }

  validation {
    condition     = var.backup.copy == null || coalesce(var.backup.retention_in_days, local.replica ? 0 : 7) > 0
    error_message = "backup.copy requires backups in this region, so backup.retention_in_days cannot be 0."
  }
}

variable "maintenance_window" {
  description = "Weekly time of the maintenance and of the changes that wait for it, in UTC, such as `sun:05:00-sun:05:30`. AWS chooses when left out. It cannot overlap the backup window."
  type        = string
  default     = null
}

variable "deletion_protection" {
  description = "Whether AWS refuses to delete the database, on by default. To delete it, turn this off in an apply, and only then remove the module."
  type        = bool
  default     = true
  nullable    = false
}

variable "final_snapshot" {
  description = "Whether deleting the database leaves a snapshot, `<name>-final-<date and time>`, which is charged until someone deletes it. On by default. It counts from the state, as the protection does: to delete without the snapshot, turn it off in the same apply that turns off `deletion_protection`, before removing the module. A replica has none."
  type        = bool
  default     = true
  nullable    = false
}

variable "auto_minor_version_upgrade" {
  description = "Whether AWS upgrades the minor version by itself, in the maintenance window. On by default. Turned off, AWS still upgrades a minor version whose support has ended."
  type        = bool
  default     = true
  nullable    = false
}

variable "allow_major_version_upgrade" {
  description = "Whether a change of `engine_version` may upgrade the major version, which stops the database and applies at once. Take a snapshot before, write this and the new version in the same change, and turn it off afterwards. To test it first, create a copy with `restore`. MySQL goes up one version at a time: 8.0, 8.4 and 9.7."
  type        = bool
  default     = false
  nullable    = false
}

variable "apply_immediately" {
  description = "Whether changes apply at once, instead of waiting for the maintenance window, together with any that are already waiting. A change of class or version, and turning the backups on or off, restart or stop the database. Changes of the port and of the options apply at once even without it. Until the window, a change that waits comes back in every plan."
  type        = bool
  default     = false
  nullable    = false
}

variable "extended_support" {
  description = "Whether the database gets the paid Extended Support after the end of the standard support of its version, in PostgreSQL and MySQL, instead of being upgraded to a newer major version. After the end, it costs about US$ 0.10 per vCPU-hour in `us-east-1` and US$ 0.21 in `sa-east-1` in the first two years, and twice that in the third: a `db.t4g.micro` has 2 vCPUs, so about US$ 146 and US$ 307 a month, far more than the database. Turned on later, the change shows in every plan but never reaches AWS: also run `aws rds modify-db-instance --engine-lifecycle-support`."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.extended_support || contains(["postgres", "mysql"], local.product)
    error_message = "extended_support only exists in postgres and mysql."
  }
}

variable "logs" {
  description = <<-EOT
    Logs of the engine that go to CloudWatch Logs, to the log groups `/aws/rds/instance/<name>/<type>`.

    - `types`: logs to send. By default, `postgresql` and `upgrade` in PostgreSQL, `error` in MySQL, MariaDB and SQL Server, `alert` in Oracle, and `diag.log` and `notify.log` in Db2. `general` and `slowquery` need the `general_log`, `slow_query_log` and `log_output = FILE` parameters, and `audit` needs the `MARIADB_AUDIT_PLUGIN` option: without them, the log group stays empty.
    - `retention_in_days`: days that the logs are kept. 30 by default.
    - `kms_key_arn`: KMS key of the log groups.
  EOT
  type = object({
    types             = optional(list(string))
    retention_in_days = optional(number, 30)
    kms_key_arn       = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition = var.logs.types == null ? true : length(setsubtract(var.logs.types, {
      postgres  = ["postgresql", "upgrade", "iam-db-auth-error"]
      mysql     = ["audit", "error", "general", "slowquery", "iam-db-auth-error"]
      mariadb   = ["audit", "error", "general", "slowquery", "iam-db-auth-error"]
      sqlserver = ["agent", "error"]
      oracle    = ["alert", "audit", "listener", "trace", "oemagent"]
      db2       = ["diag.log", "notify.log"]
    }[local.product])) == 0
    error_message = "logs.types must be logs of the engine."
  }
}

variable "database_insights" {
  description = <<-EOT
    Database Insights, on by default in the free `standard` mode. `null` turns it off. It is off by itself in MySQL and MariaDB with `micro` and `small` classes, where AWS refuses it.

    - `mode`: `standard`, the default, or `advanced`, which is paid and keeps 465 days of data.
    - `retention_in_days`: 7, a multiple of 31, or 731. 7 by default in `standard`, and 465 in `advanced`.
    - `kms_key_arn`: KMS key of the data.
  EOT
  type = object({
    mode              = optional(string, "standard")
    retention_in_days = optional(number)
    kms_key_arn       = optional(string)
  })
  default = {}

  validation {
    condition     = var.database_insights == null ? true : contains(["standard", "advanced"], var.database_insights.mode)
    error_message = "database_insights.mode must be standard or advanced."
  }

  validation {
    condition     = var.database_insights == null ? true : try(var.database_insights.retention_in_days == 7 || var.database_insights.retention_in_days == 731 || var.database_insights.retention_in_days % 31 == 0, true)
    error_message = "database_insights.retention_in_days must be 7, a multiple of 31, or 731."
  }
}

variable "enhanced_monitoring" {
  description = <<-EOT
    Metrics of the operating system, in CloudWatch Logs, or `null` to have none. The module creates the IAM role `<name>-monitoring`, which RDS takes on to write them. They go to the log group `RDSOSMetrics`, one for each account and region, which keeps them 30 days: the module neither creates nor deletes it.

    - `interval`: seconds between readings: 1, 5, 10, 15, 30 or 60. 60 by default.
    - `permissions_boundary_arn`: permissions boundary of the role. It must let the role write to `RDSOSMetrics`: otherwise RDS creates the database, turns the metrics off, and every plan proposes them again.
  EOT
  type = object({
    interval                 = optional(number, 60)
    permissions_boundary_arn = optional(string)
  })
  default = null

  validation {
    condition     = var.enhanced_monitoring == null ? true : contains([1, 5, 10, 15, 30, 60], var.enhanced_monitoring.interval)
    error_message = "enhanced_monitoring.interval must be 1, 5, 10, 15, 30 or 60 seconds."
  }
}

variable "events" {
  description = <<-EOT
    Notifications of events of the database to an SNS topic, or `null` to have none. An encrypted topic needs a KMS key of yours that RDS can use, and a topic with a policy of its own must let `events.rds.amazonaws.com` publish, which the policy that a topic is created with already does.

    - `sns_topic_arn`: topic that receives them.
    - `categories`: `availability`, `backup`, `configuration change`, `creation`, `deletion`, `failover`, `failure`, `low storage`, `maintenance`, `notification`, `read replica`, `recovery`, `restoration`, `security` and `security patching`. By default, `availability`, `failover`, `failure`, `low storage`, `maintenance`, `notification`, `read replica` and `recovery`.
  EOT
  type = object({
    sns_topic_arn = string
    categories    = optional(list(string), ["availability", "failover", "failure", "low storage", "maintenance", "notification", "read replica", "recovery"])
  })
  default = null
}

variable "tags" {
  description = "Tags of everything that the module creates and accepts them, which the snapshots copy. The rules of the security group have none."
  type        = map(string)
  default     = {}
  nullable    = false
}
