# The password, the secret that keeps it, and the connection strings that the applications read.
# The content of the secret only goes through write-only arguments, which nothing can read back, so these
# runs look at the values of the module that are written there. "xxxxxxxx" is what the mock stores.
mock_provider "aws" {
  override_during = plan

  mock_ephemeral "aws_secretsmanager_secret_version" {
    defaults = { secret_string = "xxxxxxxx" }
  }
}

override_resource {
  target          = aws_rds_cluster.this
  override_during = plan
  values = {
    endpoint            = "orders.cluster-abc.ca-central-1.rds.amazonaws.com"
    reader_endpoint     = "orders.cluster-ro-abc.ca-central-1.rds.amazonaws.com"
    cluster_resource_id = "cluster-ABC"
    master_user_secret  = [{ secret_arn = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:rds!cluster-1234-AbCdEf" }]
  }
}

override_resource {
  target          = aws_secretsmanager_secret.this[0]
  override_during = plan
  values          = { arn = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf" }
}

override_resource {
  target          = aws_secretsmanager_secret_version.password[0]
  override_during = plan
  values          = { version_id = "11111111-1111-1111-1111-111111111111" }
}

override_resource {
  target          = aws_secretsmanager_secret_version.connection[0]
  override_during = plan
  values = {
    version_id = "connection-version"
    secret_arn = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
  }
}

variables {
  name           = "orders"
  engine         = "aurora-postgresql"
  engine_version = "17"
  capacity       = { min = 0.5, max = 4 }
  database_name  = "orders"
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1" }
  tags           = { team = "shop" }
}

run "the_module_keeps_the_password" {
  command = plan

  assert {
    condition = (
      aws_secretsmanager_secret.this[0].name == "orders-credentials" && aws_secretsmanager_secret.this[0].recovery_window_in_days == 0
      && aws_secretsmanager_secret.this[0].tags == tomap({ team = "shop" }) && aws_rds_cluster.this.master_username == "dbadmin"
      && output.username == "dbadmin"
    )
    error_message = "another secret or user"
  }

  # The first version takes both labels that AWS gives by itself, the password has a label of its own, and the
  # applications read the current one.
  assert {
    condition = (
      toset(aws_secretsmanager_secret_version.initial[0].version_stages) == toset(["initial"])
      && toset(aws_secretsmanager_secret_version.password[0].version_stages) == toset(["password-1"])
      && aws_secretsmanager_secret_version.password[0].secret_string_wo_version == 1
      && toset(aws_secretsmanager_secret_version.connection[0].version_stages) == toset(["AWSCURRENT"])
    )
    error_message = "other versions"
  }

  # The number follows the ID of the version that holds the password, and not password.version.
  assert {
    condition     = aws_rds_cluster.this.master_password_wo_version == 196820365 && aws_rds_cluster.this.manage_master_user_password != true
    error_message = "the cluster would not follow the stored password: ${aws_rds_cluster.this.master_password_wo_version}"
  }

  # 30 letters and digits, at least one of each kind: no escaping in a URL.
  assert {
    condition = (
      length(local.generated) == 30 && can(regex("^[A-Za-z0-9]+$", local.generated))
      && can(regex("[a-z]", local.generated)) && can(regex("[A-Z]", local.generated)) && can(regex("[0-9]", local.generated))
    )
    error_message = "another shape of password"
  }

  # The keys that AWS uses in the secrets of a cluster.
  assert {
    condition = (
      toset(keys(local.secret_document)) == toset(["engine", "host", "port", "username", "password", "dbname", "dbClusterIdentifier"])
      && local.secret_document.engine == "postgres" && local.secret_document.host == "orders.cluster-abc.ca-central-1.rds.amazonaws.com"
      && local.secret_document.port == 5432 && local.secret_document.username == "dbadmin" && local.secret_document.password == "xxxxxxxx"
      && local.secret_document.dbname == "orders" && local.secret_document.dbClusterIdentifier == "orders"
    )
    error_message = "another secret"
  }

  assert {
    condition = (
      output.secret_arn == "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      && output.password_version_id == "11111111-1111-1111-1111-111111111111" && output.database_name == "orders"
      && output.address == "orders.cluster-abc.ca-central-1.rds.amazonaws.com" && output.reader_address == "orders.cluster-ro-abc.ca-central-1.rds.amazonaws.com"
      && output.name == "orders" && output.resource_id == "cluster-ABC"
    )
    error_message = "other outputs"
  }

  # Each reference carries the version, so that a new password reaches the tasks in the same apply.
  assert {
    condition = jsonencode(output.ecs_secrets) == jsonencode({
      for key in ["username", "password"] : key => "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf:${key}::connection-version"
    })
    error_message = jsonencode(output.ecs_secrets)
  }
}

run "another_version_of_the_password" {
  command = plan

  variables {
    password = { version = 2 }
  }

  assert {
    condition     = toset(aws_secretsmanager_secret_version.password[0].version_stages) == toset(["password-2"]) && aws_secretsmanager_secret_version.password[0].secret_string_wo_version == 2
    error_message = "the password would stay the same"
  }
}

run "every_placeholder_of_each_connection_string_is_replaced" {
  command = plan

  variables {
    username = "app"
    port     = 6543
    connection_strings = {
      api     = "postgresql+asyncpg://{username}:{password}@{host}:{port}/{database}"
      reports = "postgresql+asyncpg://{username}:{password}@{reader_host}:{port}/{database}"
      web     = "postgres://{username}:{password}@{host}:{port}/{database}?sslmode=no-verify&application_name={database}&read={reader_host}"
      go      = "{username}:{password}@tcp({host}:{port})/{database}?tls=skip-verify"
      # A JSON in the URL has to be percent-encoded, or it would read as a placeholder.
      node = "mysql://{host}?ssl=%7B%22rejectUnauthorized%22%3Afalse%7D"
    }
  }

  assert {
    condition = local.connection_strings == tomap({
      api     = "postgresql+asyncpg://app:xxxxxxxx@orders.cluster-abc.ca-central-1.rds.amazonaws.com:6543/orders"
      reports = "postgresql+asyncpg://app:xxxxxxxx@orders.cluster-ro-abc.ca-central-1.rds.amazonaws.com:6543/orders"
      web     = "postgres://app:xxxxxxxx@orders.cluster-abc.ca-central-1.rds.amazonaws.com:6543/orders?sslmode=no-verify&application_name=orders&read=orders.cluster-ro-abc.ca-central-1.rds.amazonaws.com"
      go      = "app:xxxxxxxx@tcp(orders.cluster-abc.ca-central-1.rds.amazonaws.com:6543)/orders?tls=skip-verify"
      node    = "mysql://orders.cluster-abc.ca-central-1.rds.amazonaws.com?ssl=%7B%22rejectUnauthorized%22%3Afalse%7D"
    })
    error_message = "a placeholder was left, or another value took its place"
  }

  assert {
    condition     = alltrue([for url in values(local.connection_strings) : length(regexall("\\{[a-z_]+\\}", url)) == 0])
    error_message = "a URL with a placeholder"
  }

  assert {
    condition = (
      toset(keys(output.ecs_secrets)) == toset(["username", "password", "api", "reports", "web", "go", "node"])
      && output.ecs_secrets["reports"] == "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf:reports::connection-version"
    )
    error_message = jsonencode(output.ecs_secrets)
  }
}

# PostgreSQL has the "postgres" database when no other is created.
run "postgres_without_a_database_of_its_own" {
  command = plan

  variables {
    database_name      = null
    connection_strings = { api = "postgresql://{host}/{database}" }
  }

  assert {
    condition     = local.connection_strings["api"] == "postgresql://orders.cluster-abc.ca-central-1.rds.amazonaws.com/postgres" && output.database_name == null
    error_message = "no database in the URL"
  }
}

run "mysql_in_the_secret" {
  command = plan

  variables {
    engine             = "aurora-mysql"
    engine_version     = "8.4"
    connection_strings = { api = "mysql://{username}:{password}@{host}:{port}/{database}" }
  }

  assert {
    condition     = local.secret_document.engine == "mysql" && local.secret_document.port == 3306 && local.connection_strings["api"] == "mysql://dbadmin:xxxxxxxx@orders.cluster-abc.ca-central-1.rds.amazonaws.com:3306/orders"
    error_message = "another secret of MySQL"
  }
}

# A KMS key is left out of the real apply because of a security boundary: the test role creates no key.
run "the_secret_takes_a_key_of_yours" {
  command = plan

  variables {
    password = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/1" }
  }

  assert {
    condition     = aws_secretsmanager_secret.this[0].kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/1"
    error_message = "another key"
  }
}

# The KMS key of the secret of RDS is left out of the real apply because of a security boundary.
run "rds_keeps_the_password" {
  command = plan

  variables {
    password = { managed_by_rds = true, kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/1" }
  }

  assert {
    condition = (
      aws_rds_cluster.this.manage_master_user_password && aws_rds_cluster.this.master_user_secret_kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/1"
      && length(aws_secretsmanager_secret.this) == 0 && length(aws_secretsmanager_secret_version.initial) == 0
      && length(aws_secretsmanager_secret_version.password) == 0 && length(aws_secretsmanager_secret_version.connection) == 0
    )
    error_message = "the module still keeps a password"
  }

  # Without a version: RDS changes it by itself.
  assert {
    condition = (
      output.secret_arn == "arn:aws:secretsmanager:ca-central-1:123456789012:secret:rds!cluster-1234-AbCdEf" && output.password_version_id == null
      && jsonencode(output.ecs_secrets) == jsonencode({
        for key in ["username", "password"] : key => "arn:aws:secretsmanager:ca-central-1:123456789012:secret:rds!cluster-1234-AbCdEf:${key}::"
      })
    )
    error_message = jsonencode(output.ecs_secrets)
  }
}

run "iam_logins_only_when_asked" {
  command = plan

  assert {
    condition     = !aws_rds_cluster.this.iam_database_authentication_enabled
    error_message = "IAM logins without being asked"
  }
}

run "iam_logins" {
  command = plan

  variables {
    iam_authentication = true
  }

  assert {
    condition     = aws_rds_cluster.this.iam_database_authentication_enabled
    error_message = "no IAM logins"
  }
}
