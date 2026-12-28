variable "name" {
  description = "Name of the cluster, from 1 to 63 lowercase letters, digits and hyphens, starting with a letter, or up to 53 with `enhanced_monitoring`. Each instance is named `<name>-<key>`, which has up to 63 too. The name of everything else that the module creates starts with it, so it cannot change after the cluster exists."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^[a-z][a-z0-9]*(-[a-z0-9]+)*$", var.name)) && length(var.name) <= 63
    error_message = "name must have from 1 to 63 lowercase letters, digits and hyphens, start with a letter, and not end with a hyphen or have two in a row, such as orders."
  }

  validation {
    condition     = var.enhanced_monitoring == null ? true : length(var.name) <= 53
    error_message = "name must have up to 53 characters with enhanced_monitoring, because the role is \"<name>-monitoring\". Write a shorter one."
  }
}

variable "engine" {
  description = "Engine of the cluster: `aurora-postgresql` or `aurora-mysql`. It cannot change."
  type        = string
  nullable    = false

  validation {
    condition     = contains(["aurora-postgresql", "aurora-mysql"], var.engine)
    error_message = "engine must be aurora-postgresql or aurora-mysql. Another engine of RDS is the rds-instance module."
  }
}

variable "engine_version" {
  description = "Version of the engine. Write the major one, such as `17` for PostgreSQL or `8.4` for MySQL, and AWS creates the cluster in its default minor version, which is not always the newest. Or write the whole one, such as `17.12` or `8.4.mysql_aurora.8.4.12`, to be born in it. Either way, AWS upgrades the minor version by itself, unless `auto_minor_version_upgrade` is off, and the code stays behind without a difference in the plan. A new major version needs `allow_major_version_upgrade`, and a smaller one than the cluster runs is refused: Aurora does not go back. To come from an `rds-instance`, write the whole version: the one of the instance, or a newer minor one of the same major."
  type        = string
  nullable    = false

  validation {
    condition = var.engine == "aurora-postgresql" ? can(regex("^[0-9]+(\\.[0-9]+)?$", var.engine_version)) : (
      var.engine == "aurora-mysql" ? can(regex("^[0-9]+\\.[0-9]+(\\.mysql_aurora\\.[0-9]+\\.[0-9]+\\.[0-9]+)?$", var.engine_version)) : true
    )
    error_message = "engine_version must be in the format of the engine: the major version, such as 17 for aurora-postgresql and 8.4 for aurora-mysql, or the whole one, such as 17.12 and 8.4.mysql_aurora.8.4.12."
  }
}

variable "instance_class" {
  description = "Class of the instances that do not say theirs. `db.serverless`, the default, scales between the limits of `capacity`. A fixed class, such as `db.t4g.medium` or `db.r6g.large`, has a predictable price: the smallest one is `db.t4g.medium`, with 4 GiB, and AWS recommends the `t` classes only for development and test. A change restarts every instance that has this class at once, waits for the maintenance window unless `apply_immediately` is set, and can take 15 minutes or more in PostgreSQL. To change the class with the database running, add an instance with the new one, apply, and take the old one out in the next apply."
  type        = string
  default     = "db.serverless"
  nullable    = false

  validation {
    condition     = can(regex("^db\\.(serverless|[a-z0-9]+\\.[a-z0-9.-]+)$", var.instance_class))
    error_message = "instance_class must be db.serverless or a class of RDS, such as db.r6g.large."
  }
}

variable "capacity" {
  description = <<-EOT
    Capacity of the `db.serverless` instances, in ACUs, each one about 2 GiB of memory with CPU in proportion. Required when an instance has that class. Once used, it stays in the call, even after every instance has a fixed class, where it has no effect nor cost: AWS never takes the range out of a cluster.

    - `min`: 0, which turns the pause on, or from 0.5 to `max`, in steps of 0.5.
    - `max`: from 1 to 256, in steps of 0.5.
    - `pause_after`: seconds without a connection until the pause, from 300 to 86400, 300 by default. Only with `min = 0`.

    A change of the range applies at once and interrupts nothing. Only one change is refused: the provider ignores a `min` that goes from 1 or more to 0, so apply `min = 0.5` first.

    Each instance is paid apart, for the ACUs that it has at each moment. The price is on https://aws.amazon.com/rds/aurora/pricing/.

    With `min = 0`, the compute stops after `pause_after` without connections and is not charged: you only pay the disk, the backups beyond the free ones and the secret. The first connection after that waits about 15 seconds, or 30 or more after more than a day stopped, so the application has to close its idle connections, wait longer than that for one, and try again. These keep the database awake, and AWS does not warn of it: any open connection, even an idle one of the pool of the application; an instance of a fixed class; RDS Proxy; logical replication or the binary log; a zero-ETL integration; a global database. The Data API, a connection attempt and a change of parameters wake it up, and AWS wakes it now and then for maintenance. `pg_cron` and the event scheduler of MySQL do not wake it, and a run that falls in the pause is skipped. The pause needs PostgreSQL 15.7, 16.3, 17.4 or 18.3, or later, or MySQL 3.08 or later.

    The limit of connections comes from `max`, and only changes when the instance restarts: with 1, it is 90 in MySQL and about 190 in PostgreSQL, and with 4, 135 and 840. With `min` 0 or 0.5, PostgreSQL takes at most 2000.
  EOT
  type = object({
    min         = number
    max         = number
    pause_after = optional(number)
  })
  default = null

  validation {
    condition     = var.capacity == null ? true : try(var.capacity.min == 0 || (var.capacity.min >= 0.5 && var.capacity.min <= var.capacity.max), false)
    error_message = "capacity.min must be 0, which turns the pause on, or from 0.5 to capacity.max, such as 0.5."
  }

  validation {
    condition     = var.capacity == null ? true : try(var.capacity.max >= 1 && var.capacity.max <= 256, false)
    error_message = "capacity.max must be from 1 to 256 ACUs, such as 4."
  }

  validation {
    condition     = var.capacity == null ? true : try(var.capacity.min % 0.5 == 0 && var.capacity.max % 0.5 == 0, false)
    error_message = "capacity.min and capacity.max must be in steps of 0.5 ACU, such as 1.5."
  }

  validation {
    condition     = var.capacity == null ? true : try(var.capacity.pause_after >= 300 && var.capacity.pause_after <= 86400, true)
    error_message = "capacity.pause_after must be from 300 to 86400 seconds, or left out for 300."
  }

  validation {
    condition     = var.capacity == null ? true : var.capacity.pause_after == null || var.capacity.min == 0
    error_message = "capacity.pause_after only counts with the pause: write capacity.min = 0, or take pause_after out."
  }

  validation {
    condition     = var.capacity != null || !contains(values(local.instance_classes), "db.serverless")
    error_message = "capacity is required with a db.serverless instance, such as capacity = { min = 0.5, max = 4 }, or write a fixed instance_class in every instance."
  }

  validation {
    condition = var.capacity == null ? true : (
      var.capacity.min != 0
      || alltrue([for class in values(local.instance_classes) : class == "db.serverless"])
      || alltrue([for key, instance in var.instances : instance.promotion_tier >= 2 if local.instance_classes[key] == "db.serverless"])
    )
    error_message = "capacity.min = 0 next to an instance of a fixed class only pauses the db.serverless instances of promotion_tier 2 or more: write promotion_tier = 2 in each of them, or a capacity.min of 0.5 or more."
  }
}

variable "instances" {
  description = <<-EOT
    Instances of the cluster, from 1 to 16, by any key of lowercase letters, digits and hyphens, which goes in the name of each one, `<name>-<key>`. One, `"1"`, by default. One of them writes and the others read and take over if it fails, so do not name them after roles, which change in a failover. Adding or taking one out does not touch the others.

    With one instance only, AWS rebuilds it in the same zone when it fails, usually in less than 10 minutes. AWS does not move it to another zone: if the whole zone fails, bring the database back with an instance of another key, with an `availability_zone` in another zone. With two, the other one takes over in less than 60 seconds. AWS does not promise that they are born in different zones, and the plan warns when all of them are in one.

    Each value is an object:

    - `instance_class`: class of this instance. `instance_class` by default. An instance of a fixed class keeps the writer, and the readers of `promotion_tier` 0 and 1, from pausing: with `capacity.min = 0`, every `db.serverless` instance next to it needs 2 or more.
    - `promotion_tier`: from 0 to 15, the order in which the readers take over. 1 by default. With 0 or 1, a `db.serverless` reader follows the capacity of the writer, takes over at the right size and costs as much. From 2 on, it scales and pauses on its own.
    - `availability_zone`: zone of the instance. It has to be one of the three where AWS put the cluster, which in a region with more of them may not be the ones that you expect. Without it, AWS chooses one that fits. It cannot change: to move an instance, add one with another key and then take this one out.
    - `maintenance_window`: weekly window of what was deferred on this instance. `maintenance_window` by default.
  EOT
  type = map(object({
    instance_class     = optional(string)
    promotion_tier     = optional(number, 1)
    availability_zone  = optional(string)
    maintenance_window = optional(string)
  }))
  default  = { "1" = {} }
  nullable = false

  validation {
    condition     = length(var.instances) >= 1 && length(var.instances) <= 16
    error_message = "instances must have from 1 to 16 instances, such as { \"1\" = {} }."
  }

  validation {
    condition     = alltrue([for key in keys(var.instances) : can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", key))])
    error_message = "instances must have keys of lowercase letters, digits and hyphens, without a hyphen at the ends or two in a row, such as \"1\" or \"reports\"."
  }

  validation {
    condition     = alltrue([for key in keys(var.instances) : length("${var.name}-${key}") <= 63])
    error_message = "instances must have keys that fit, with name, in the 63 characters of \"<name>-<key>\": write a shorter key or name."
  }

  validation {
    condition     = alltrue([for instance in values(var.instances) : instance.promotion_tier >= 0 && instance.promotion_tier <= 15])
    error_message = "instances[*].promotion_tier must be from 0 to 15, such as 1."
  }

  validation {
    condition     = alltrue([for instance in values(var.instances) : instance.instance_class == null || can(regex("^db\\.(serverless|[a-z0-9]+\\.[a-z0-9.-]+)$", instance.instance_class))])
    error_message = "instances[*].instance_class must be db.serverless or a class of RDS, such as db.r6g.large."
  }
}

variable "database_name" {
  description = "First database, created with the cluster, starting with a letter, with up to 63 letters, digits and underscores. PostgreSQL always has `postgres`, and MySQL starts with no database without it. It cannot change, nor be taken out. On a cluster that was created without it, writing it later only names the database in the connection strings and in the secret: create it with SQL. With `restore` or `replica_of`, write the one of the source, or none if it has none: no database is created. Other databases, like other users, are created with SQL."
  type        = string
  default     = null

  validation {
    condition     = var.database_name == null ? true : can(regex("^[A-Za-z][A-Za-z0-9_]{0,62}$", var.database_name))
    error_message = "database_name must start with a letter and have up to 63 letters, digits and underscores, such as orders."
  }
}

variable "username" {
  description = "Main user of the database, starting with a letter, with up to 16 letters, digits and underscores. AWS asks for only letters and digits in Aurora, so keep to them. It cannot change. With `restore` or `replica_of`, write the one of the source. Security Hub reports `admin` and `postgres`."
  type        = string
  default     = "dbadmin"
  nullable    = false

  validation {
    condition     = can(regex("^[A-Za-z][A-Za-z0-9_]{0,15}$", var.username))
    error_message = "username must start with a letter and have up to 16 letters, digits and underscores, such as dbadmin."
  }
}

variable "port" {
  description = "Port of the database, from 1150 to 65535. By default, the one of the engine: 5432 for PostgreSQL and 3306 for MySQL. A change restarts every instance at once, outside the maintenance window."
  type        = number
  default     = null

  validation {
    condition     = var.port == null ? true : var.port >= 1150 && var.port <= 65535
    error_message = "port must be from 1150 to 65535, or left out for the one of the engine."
  }
}

variable "restore" {
  description = <<-EOT
    Creates the cluster from another database, with exactly one of the three attributes. It only counts when the cluster is created: taking it out later keeps the cluster, and adding it to a cluster that exists is refused. The copy has the main user, the first database and the encryption of its source: write `username` and `database_name` as they are there. A wrong one is only refused once AWS creates the cluster, and the message says what it is: correct the call and apply again. AWS may not tell the first database of a copy, so check `database_name` yourself. The new cluster needs another `name` than a source that stays.

    - `snapshot`: name or ARN of a snapshot of a cluster, or the ARN of a snapshot of an instance, which is only taken by its ARN, as when coming from the `rds-instance` module. The cluster keeps the key of the snapshot, unless `encryption.kms_key_arn` has another one. A snapshot that is not encrypted needs that key: without it, the cluster can be born without encryption, which the module refuses.
    - `point_in_time`: a full copy of a cluster as it was at an instant of its backups, with exactly one of `source_name`, its identifier, or `source_resource_id`, for a cluster that no longer exists. `time` is the instant in UTC, such as `2026-12-27T10:00:00Z`, or the latest restorable one when left out. `encryption.kms_key_arn` changes the key of an encrypted source.
    - `clone_of`: name or ARN of a cluster of the same region. The clone is ready in minutes, and only what changes in it and its instances are paid. A source takes up to 15 clones, and the 16th is a full copy. It needs a source with at least one instance, and wakes a paused one up. It keeps the key of the source, and its Backtrack does not go back to before it was born.

    A source that is not encrypted cannot come in by `point_in_time` nor `clone_of`: AWS refuses a key for them, and the module refuses a copy without encryption. Take a snapshot of it and use `snapshot`, with `encryption.kms_key_arn`.

    A second apply completes the copy, which does not take `auto_minor_version_upgrade` of the cluster, Database Insights nor the Data API. A point in time and a clone are born in the version of the source, so write its major version: a newer minor one in `engine_version` only counts in that second apply, and a newer major one is an upgrade after the copy exists, with `allow_major_version_upgrade`. They are also born enrolled in the paid Extended Support, which only costs after the end of the standard support: the plan warns of it, and `extended_support` says what AWS documents about leaving.

    If something fails right after AWS creates the cluster, Terraform marks it to be replaced. Before applying again, run `terraform untaint 'module.<name>.aws_rds_cluster.this'`, and raise `password.version`, so that the cluster surely has the password of the secret.
  EOT
  type = object({
    snapshot = optional(string)
    point_in_time = optional(object({
      source_name        = optional(string)
      source_resource_id = optional(string)
      time               = optional(string)
    }))
    clone_of = optional(string)
  })
  default = null

  validation {
    condition     = var.restore == null ? true : length([for source in [var.restore.snapshot, var.restore.point_in_time, var.restore.clone_of] : true if source != null]) == 1
    error_message = "restore must have exactly one of snapshot, point_in_time and clone_of, such as restore = { snapshot = \"orders-final-20261227120000\" }."
  }

  validation {
    condition     = var.restore == null ? true : var.restore.point_in_time == null ? true : (var.restore.point_in_time.source_name != null) != (var.restore.point_in_time.source_resource_id != null)
    error_message = "restore.point_in_time must have exactly one of source_name, the identifier of the cluster, and source_resource_id, its resource ID, for one that no longer exists."
  }
}

variable "replica_of" {
  description = <<-EOT
    Database of the `rds-instance` module that the cluster replicates, passed whole: `replica_of = module.database`. The cluster follows what is written there until this line is taken out, which promotes it, without recreating it. The introduction of the module has the whole way from one to the other.

    While it is a replica, the cluster gets no user, password nor database of its own: all come from the source. Its secret, `<name>-credentials`, has the password of the source with the addresses of the cluster. Write `username` and `database_name` as they are in the source, and another one is refused at the plan, because after the promotion they cannot change. In PostgreSQL, the replica only takes reads. In MySQL, writing to it before the promotion can break the replication.

    Taking the line out promotes the cluster, which gets a password of its own in the same apply. Do not add it to a cluster that exists: the plan does not refuse it, and the apply fails only after it destroys the versions of the secret. The next apply, without the line, then draws another password and sets it in the cluster, as a change of `password.version` does. While it is a replica, do not take out its only instance, not even to add one with another key: the provider promotes the cluster to delete its last instance, for good. If something fails right after AWS creates the cluster, do not let Terraform replace it, which would copy everything again: run `terraform untaint 'module.<name>.aws_rds_cluster.this'`.

    The cluster is always encrypted. A source that is not, which `rds-instance` only leaves with `encryption.enabled = false`, needs `encryption.kms_key_arn`.

    AWS makes one Aurora replica of an instance, and none of an instance that has a replica in another region. In PostgreSQL, the source is in the same account and region, and its `UNLOGGED` tables stay behind. In MySQL, MyISAM and compressed tables are converted, and only copied up to 8 TiB, so converting them in the source before shortens the copy, and 8.0.11, 8.0.13 and 8.0.15 do not go to Aurora 3.05 or newer.

    Only these attributes are read from what is passed:

    - `arn`: of the source.
    - `engine`: of the source, `postgres` with `aurora-postgresql` and `mysql` with `aurora-mysql`.
    - `username` and `database_name`: of the source, which the call writes too.
    - `secret_arn` and `password_version_id`: the secret where the cluster reads the password of the source. A source with `password.managed_by_rds` is refused.
  EOT
  type = object({
    arn                 = string
    engine              = string
    username            = string
    database_name       = string
    secret_arn          = string
    password_version_id = string
  })
  default = null

  validation {
    condition     = var.replica_of == null || var.restore == null
    error_message = "replica_of cannot be combined with restore: a cluster is born from one source. Keep one of the two."
  }

  validation {
    condition     = var.replica_of == null || !var.password.managed_by_rds
    error_message = "replica_of cannot be combined with password.managed_by_rds: until the promotion, the cluster has the password of its source. Take managed_by_rds out, and turn it on after the promotion."
  }

  validation {
    condition     = var.replica_of == null ? true : var.replica_of.engine == (var.engine == "aurora-mysql" ? "mysql" : "postgres")
    error_message = "replica_of must be a postgres database with engine = \"aurora-postgresql\", or a mysql one with engine = \"aurora-mysql\", and this one is ${coalesce(try(var.replica_of.engine, ""), "?")}. Write the engine of its pair: no other engine can be replicated into Aurora."
  }

  validation {
    condition     = var.replica_of == null ? true : var.replica_of.secret_arn != null && var.replica_of.password_version_id != null
    error_message = "replica_of must be a database whose password is not managed by RDS: the cluster reads it from the secret of the source until the promotion. Take password.managed_by_rds out of the source and apply it first."
  }

  validation {
    condition     = var.replica_of == null ? true : var.replica_of.username == var.username
    error_message = "username must be the one of replica_of, which the cluster takes and cannot change after the promotion: ${try("write username = \"${var.replica_of.username}\"", "write the one of the source")}."
  }

  validation {
    condition     = var.replica_of == null ? true : var.replica_of.database_name == var.database_name
    error_message = "database_name must be the one of replica_of, which the cluster takes and cannot change after the promotion: ${try("write database_name = \"${var.replica_of.database_name}\"", "take database_name out, as the source has none")}."
  }
}

variable "encryption" {
  description = <<-EOT
    Encryption at rest of the disk and the backups, which is always on. It cannot change after the cluster is created.

    - `kms_key_arn`: ARN of a KMS key of yours. By default, the key that AWS manages for RDS, or with `restore` or `replica_of` the key of the source. In a restore of a snapshot or of a point in time, it can be another key. A source that is not encrypted takes a key here in `replica_of` and in a restore of a snapshot of it. AWS refuses one in a point in time and in a clone of such a source: take a snapshot of it first.
  EOT
  type = object({
    kms_key_arn = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.encryption.kms_key_arn == null ? true : can(regex("^arn:[^:]+:kms:[^:]+:[0-9]{12}:key/", var.encryption.kms_key_arn))
    error_message = "encryption.kms_key_arn must be the ARN of a KMS key, arn:aws:kms:<region>:<account>:key/<id>, and not its ID or an alias."
  }
}

variable "io_optimized" {
  description = "Whether the cluster uses I/O-Optimized, which charges no I/O, with more expensive compute and disk. It pays off when I/O is more than 25% of what you spend with Aurora. `false` by default. It can be turned on once every 30 days and off at any time, without restarting the database, except in a class with an NVMe disk. It needs PostgreSQL 15.2, 16.1, 17.4 or 18.3, or later, or MySQL 3.03.1 or later in 8.0 and 8.4.7 or later in 8.4."
  type        = bool
  default     = false
  nullable    = false
}

variable "ca_certificate" {
  description = "Certificate authority of the certificate of the server of every instance, such as `rds-ca-rsa2048-g1`, `rds-ca-rsa4096-g1` or `rds-ca-ecc384-g1`. By default, the one of the region. A client that checks the certificate needs a bundle that has this authority."
  type        = string
  default     = null
}

variable "feature_role_arns" {
  description = "IAM roles that the database takes on to reach other services. In PostgreSQL, the key is the name of the feature: `s3Import`, `s3Export` or `Lambda`. In MySQL, the key is only a label, and the ARN also goes in `parameters`, such as in `aws_default_s3_role` or `aws_default_lambda_role`."
  type        = map(string)
  default     = {}
  nullable    = false
}

variable "password" {
  description = <<-EOT
    Password of the main user, which the module generates and keeps in the secret `<name>-credentials`, without it passing through the code, the state or the plan.

    - `version`: raise it to change the password. The cluster and the secret get the new one in the same apply: open connections stay, and new ones with the previous password fail until the clients read the new one. If a change fails halfway, also right after a promotion, Terraform does not try it again: raise the number again. A replica has the password of its source until it is promoted.
    - `kms_key_arn`: KMS key of the secret. By default, the one that AWS manages for Secrets Manager.
    - `managed_by_rds`: hands the password to RDS, which keeps it in a secret of its own, `rds!cluster-…`, and changes it every 7 days. The module then creates no secret and refuses `connection_strings` and `replica_of`. `false` by default.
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
    error_message = "password.version cannot be combined with password.managed_by_rds: RDS changes the password by itself. Take version out."
  }
}

variable "connection_strings" {
  description = <<-EOT
    Connection strings of the database, as a map of name to template, each one written to the secret under its name and in `ecs_secrets`. A template takes `{username}`, `{password}`, `{host}`, `{reader_host}`, `{port}` and `{database}`, and any other text between braces is refused, so percent-encode a brace in a URL, as in `?ssl=%7B%22rejectUnauthorized%22%3Afalse%7D`. The password is only letters and digits, so it needs no escaping.

    `{host}` is the address that writes. `{reader_host}` is the one that reads, spread over the readers: with one instance only, it points to it and takes writes.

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
    error_message = "connection_strings cannot be combined with password.managed_by_rds: they would have the previous password after each rotation. Take one of the two out."
  }

  validation {
    condition     = alltrue([for template in values(var.connection_strings) : length(setsubtract(regexall("\\{[^{}]*\\}", template), ["{username}", "{password}", "{host}", "{reader_host}", "{port}", "{database}"])) == 0])
    error_message = "connection_strings[*] can only have these between braces: {username}, {password}, {host}, {reader_host}, {port} and {database}."
  }

  validation {
    condition     = length(setintersection(keys(var.connection_strings), ["engine", "host", "port", "username", "password", "dbname", "dbClusterIdentifier"])) == 0
    error_message = "connection_strings cannot have the names engine, host, port, username, password, dbname and dbClusterIdentifier, which the secret already has. Write another name."
  }

  validation {
    condition     = local.postgresql || !anytrue([for template in values(var.connection_strings) : strcontains(template, "{database}")]) || var.database_name != null
    error_message = "connection_strings[*] can only have {database} in aurora-mysql when database_name is set: write database_name, or take {database} out."
  }
}

variable "iam_authentication" {
  description = "Whether the database takes IAM logins. Who logs in needs `rds-db:connect` on `arn:aws:rds-db:<region>:<account>:dbuser:<resource_id>/<user>`, with the `resource_id` output, and each token is good for 15 minutes. It takes from 300 to 1000 MiB of memory, and 0.5 ACU has 1 GiB. In PostgreSQL, a user that gets the `rds_iam` role only logs in with IAM, even the main one."
  type        = bool
  default     = false
  nullable    = false
}

variable "require_tls" {
  description = "Whether the database refuses connections without TLS, on by default. It sets `rds.force_ssl` in PostgreSQL and `require_secure_transport` in MySQL, only where that differs from the default of the version."
  type        = bool
  default     = true
  nullable    = false
}

variable "subnet_ids" {
  description = "Subnets of the cluster, from 2 to 20, in two availability zones or more, such as the `isolated_subnet_ids` of the `vpc` module."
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
    error_message = "security_group.client_cidr_ipv4[*] cannot have a /0 prefix, as 0.0.0.0/0, which opens the database to the internet. Write the range of who connects, such as 10.0.0.0/16."
  }
}

variable "security_group_ids" {
  description = "IDs of security groups that already exist, to add to the cluster. At least one is required without `security_group`: with none, RDS would use the default group of the VPC."
  type        = list(string)
  default     = []
  nullable    = false

  validation {
    condition     = length(var.security_group_ids) >= 1 || var.security_group != null
    error_message = "security_group_ids must have at least one security group, unless security_group is set. Without any, RDS would use the default group of the VPC."
  }
}

variable "publicly_accessible" {
  description = "Whether every instance has a public address. It also needs public subnets and a rule that lets the client in, such as `security_group.client_cidr_ipv4` with its address."
  type        = bool
  default     = false
  nullable    = false
}

variable "data_api" {
  description = "Whether SQL can be sent over HTTPS, by the Data API, without a way into the VPC, as from a Lambda function or from the console. `false` by default. It does not exist in `t` classes, and only talks to the writer. Who calls needs `rds-data:ExecuteStatement`, `rds-data:BatchExecuteStatement`, `rds-data:BeginTransaction`, `rds-data:CommitTransaction` and `rds-data:RollbackTransaction` on the ARN of the cluster, and `secretsmanager:GetSecretValue` on `secret_arn`: the AWS policy `AmazonRDSDataFullAccess` does not reach the secret of the module. Each call takes up to 45 seconds and returns up to 1 MiB, and a million of them costs about US$ 0.35 in `us-east-1` and US$ 0.70 in `sa-east-1`. It needs PostgreSQL 15.3, 16.1, 17.4 or 18.3, or later, or MySQL 3.07 or later in 8.0 and 8.4.7 or later in 8.4."
  type        = bool
  default     = false
  nullable    = false

  validation {
    condition     = !var.data_api || !anytrue([for class in values(local.instance_classes) : startswith(class, "db.t")])
    error_message = "data_api does not exist in t classes: write db.serverless or another class, such as db.r6g.large, in every instance, or take data_api out."
  }
}

variable "backup" {
  description = <<-EOT
    Automated backups of the cluster, which also allow a restore to a point in time. Aurora does not turn them off. They are free up to the size of the database, so with 1 day of retention they cost nothing.

    - `retention_in_days`: from 1 to 35. 7 by default.
    - `window`: daily time of the backup, in UTC, such as `04:00-04:30`. AWS chooses when left out.
  EOT
  type = object({
    retention_in_days = optional(number, 7)
    window            = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition     = var.backup.retention_in_days >= 1 && var.backup.retention_in_days <= 35
    error_message = "backup.retention_in_days must be from 1 to 35: Aurora does not turn the backups off."
  }
}

variable "backtrack_hours" {
  description = "Hours that Backtrack can go back, in MySQL only, up to 72. 0, the default, turns it off. It rewinds the whole cluster in place, in minutes, and drops the connections. It can only be turned on when the cluster is created or restored from a snapshot, it is charged by the change records, and some regions, such as `sa-east-1`, do not have it."
  type        = number
  default     = 0
  nullable    = false

  validation {
    condition     = var.backtrack_hours >= 0 && var.backtrack_hours <= 72
    error_message = "backtrack_hours must be from 0, which turns Backtrack off, to 72."
  }

  validation {
    condition     = var.backtrack_hours == 0 || var.engine == "aurora-mysql"
    error_message = "backtrack_hours only exists in aurora-mysql: take it out."
  }
}

variable "parameters" {
  description = <<-EOT
    Parameters of the engine, by their AWS names, in the parameter group of the cluster, which applies to every instance. Write each value as AWS returns it, and do not write the default one, which can leave a difference in every plan. A `db.serverless` instance ignores your `shared_buffers`, in PostgreSQL, and `innodb_buffer_pool_size`, `innodb_purge_threads`, `table_definition_cache` and `table_open_cache`, in MySQL. These only exist in the group of an instance, which the module does not create: `aurora_temp_space_size`, `rds.aurora_connection_max_cpu_limit`, `rds.aurora_connection_max_memory_limit`, `rds.enable_availability_protection`, `rds.enable_memory_management` and `rds.memory_allocation_guard`. MySQL audits with `server_audit_logging = 1` and `server_audit_events`, and no option group. Each value is an object:

    - `value`: value of the parameter.
    - `apply_method`: `immediate` or `pending-reboot`. `immediate` by default. A static parameter needs `pending-reboot`, or the apply fails: a new cluster starts with it, and in one that exists it only takes effect after a reboot by hand.
  EOT
  type = map(object({
    value        = string
    apply_method = optional(string, "immediate")
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for name in keys(var.parameters) : name == lower(name)])
    error_message = "parameters must have names in lowercase, as AWS returns them, such as work_mem."
  }

  validation {
    condition     = alltrue([for parameter in values(var.parameters) : contains(["immediate", "pending-reboot"], parameter.apply_method)])
    error_message = "parameters[*].apply_method must be immediate or pending-reboot."
  }
}

variable "logs" {
  description = <<-EOT
    Logs of the engine that go to CloudWatch Logs, to the log groups `/aws/rds/cluster/<name>/<type>`.

    - `types`: logs to send: `postgresql`, `instance` and `iam-db-auth-error` in PostgreSQL, and `error`, `audit`, `general`, `slowquery`, `instance` and `iam-db-auth-error` in MySQL. By default, `postgresql` in PostgreSQL and `error` in MySQL. `postgresql` has what the `log_*` parameters send, such as `log_min_duration_statement`. `audit` needs `server_audit_logging`, and `general` and `slowquery` need `general_log` and `slow_query_log`, in `parameters`: without them, the log group stays empty. AWS does not document what `instance` has.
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
    condition = var.logs.types == null ? true : length(setsubtract(var.logs.types, var.engine == "aurora-mysql" ? (
      ["error", "audit", "general", "slowquery", "instance", "iam-db-auth-error"]
    ) : ["postgresql", "instance", "iam-db-auth-error"])) == 0
    error_message = "logs.types must be logs of the engine: postgresql, instance and iam-db-auth-error in aurora-postgresql, and error, audit, general, slowquery, instance and iam-db-auth-error in aurora-mysql."
  }
}

variable "database_insights" {
  description = <<-EOT
    Database Insights, on by default in the free `standard` mode, except where it gets in the way: when an instance is `db.serverless` and `capacity.min` is below 2, because collecting holds the capacity above the minimum, and AWS recommends 2 ACUs or more; and in MySQL when an instance is `t3`, `micro` or `small`, where AWS refuses it. `null` turns it off.

    - `mode`: `standard` or `advanced`. Once written, it always applies. `advanced` is paid, about US$ 2.28 a month for each ACU, or US$ 18.25 for each instance of 2 vCPUs, in `us-east-1`, and asks for 465 days of data.
    - `retention_in_days`: 7, a multiple of 31 up to 713, which is 23 months, or 731. 7 by default in `standard`, and 465 in `advanced`.
    - `kms_key_arn`: KMS key of the data.
  EOT
  type = object({
    mode              = optional(string)
    retention_in_days = optional(number)
    kms_key_arn       = optional(string)
  })
  default = {}

  validation {
    condition     = var.database_insights == null ? true : var.database_insights.mode == null ? true : contains(["standard", "advanced"], var.database_insights.mode)
    error_message = "database_insights.mode must be standard or advanced, or left out."
  }

  validation {
    condition     = var.database_insights == null ? true : try(var.database_insights.retention_in_days == 7 || var.database_insights.retention_in_days == 731 || (var.database_insights.retention_in_days % 31 == 0 && var.database_insights.retention_in_days >= 31 && var.database_insights.retention_in_days <= 713), true)
    error_message = "database_insights.retention_in_days must be 7, a multiple of 31 from 31 to 713, such as 93, or 731."
  }
}

variable "enhanced_monitoring" {
  description = <<-EOT
    Metrics of the operating system of every instance, in CloudWatch Logs, or `null` to have none. The module creates the IAM role `<name>-monitoring`, which RDS takes on to write them. They go to the log group `RDSOSMetrics`, one for each account and region, which keeps them 30 days: the module neither creates nor deletes it.

    - `interval`: seconds between readings: 1, 5, 10, 15, 30 or 60. 60 by default.
    - `permissions_boundary_arn`: permissions boundary of the role. It must let the role write to `RDSOSMetrics`: otherwise RDS creates the instances, turns the metrics off, and every plan proposes them again.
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
    Notifications of events to an SNS topic, or `null` to have none. The module makes two subscriptions: `<name>`, of the cluster, and `<name>-instances`, of its instances. An encrypted topic needs a KMS key of yours that RDS can use, and a topic with a policy of its own must let `events.rds.amazonaws.com` publish, which the policy that a topic is created with already does.

    - `sns_topic_arn`: topic that receives them.
    - `cluster_categories`: `configuration change`, `creation`, `deletion`, `failover`, `failure`, `global failover`, `maintenance`, `notification` and `serverless`. By default, `failover`, `failure`, `maintenance` and `notification`.
    - `instance_categories`: `availability`, `backtrack`, `configuration change`, `creation`, `deletion`, `failure`, `low storage`, `maintenance`, `notification`, `read replica`, `recovery`, `restoration`, `security patching` and `serverless`. By default, `availability`, `failure`, `low storage`, `maintenance` and `recovery`, without `notification`, which tells of every pause and resume of an instance, as `serverless` does.
  EOT
  type = object({
    sns_topic_arn       = string
    cluster_categories  = optional(list(string), ["failover", "failure", "maintenance", "notification"])
    instance_categories = optional(list(string), ["availability", "failure", "low storage", "maintenance", "recovery"])
  })
  default = null
}

variable "maintenance_window" {
  description = "Weekly time of the maintenance of the cluster, such as the upgrades of the version and of the system, and of the changes that wait for it, in UTC, such as `sun:05:00-sun:05:30`. Also the window of the instances that do not say theirs, for what was deferred on them. AWS chooses when left out. It cannot overlap the backup window."
  type        = string
  default     = null
}

variable "deletion_protection" {
  description = "Whether nothing of the database can be deleted, on by default. AWS refuses to delete the cluster, but not its instances: what keeps them, the network rules and the secret is an empty log group, `/aws/rds/cluster/<name>/deletion-protection`, which AWS also refuses to delete and Terraform has to delete first. It costs nothing, so do not delete it by hand. To delete the database, turn this off in an apply, and only then remove the module. It does not stop who deletes an instance in the console, uses `-target` or `-replace`, or takes an instance out of `instances`. Who applies the module also needs `logs:PutLogGroupDeletionProtection`."
  type        = bool
  default     = true
  nullable    = false
}

variable "final_snapshot" {
  description = "Whether deleting the cluster leaves a snapshot, `<name>-final-<date and time>`, which is charged until someone deletes it. On by default. It counts from the state, as the protection does: to delete without the snapshot, turn it off in the same apply that turns off `deletion_protection`, before removing the module."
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
  description = "Whether a change of `engine_version` may upgrade the major version, which stops the database and applies at once. Take a snapshot before, write this and the new version in the same change, and turn it off afterwards. Test it first in a copy of the cluster. MySQL goes from 8.0 to 8.4."
  type        = bool
  default     = false
  nullable    = false
}

variable "apply_immediately" {
  description = "Whether changes apply at once, instead of waiting for the maintenance window, together with any that are already waiting. A change of class or of version restarts or stops the database. A change of the port applies at once even without it. Until the window, a change that waits comes back in every plan."
  type        = bool
  default     = false
  nullable    = false
}

variable "extended_support" {
  description = "Whether the cluster gets the paid Extended Support after the end of the standard support of its version, instead of being upgraded to a newer major version. `false` by default. After the end, each ACU costs about US$ 62 a month more in `us-east-1` and US$ 130 in `sa-east-1` in the first two years, and twice that in the third, which MySQL 8.0 does not have. Standard support ends for PostgreSQL 15 on 2028-02-29, 16 on 2029-02-28, 17 on 2030-02-28 and 18 on 2031-02-28, and for MySQL 8.0 on 2028-04-30 and 8.4 in April 2032. It counts when the cluster is created: a later change does not reach AWS through Terraform, and the plan warns of the difference, with the AWS CLI command that asks for it. Decide it then: AWS documents both that a cluster can leave Extended Support at any time and that an enrolled one stays in it for its whole life."
  type        = bool
  default     = false
  nullable    = false
}

variable "tags" {
  description = "Tags of everything that the module creates and accepts them, which the snapshots copy. The rules of the security group and the associations of the roles have none."
  type        = map(string)
  default     = {}
  nullable    = false
}
