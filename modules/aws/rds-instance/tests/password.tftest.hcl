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
  target          = aws_db_instance.this
  override_during = plan
  values = {
    address            = "orders.abc.ca-central-1.rds.amazonaws.com"
    master_user_secret = [{ secret_arn = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:rds!db-1234-AbCdEf" }]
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
  engine         = "postgres"
  engine_version = "17"
  instance_class = "db.t4g.micro"
  storage        = { size = 20 }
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
      && aws_secretsmanager_secret.this[0].tags == tomap({ team = "shop" }) && aws_db_instance.this.username == "dbadmin"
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
    condition     = aws_db_instance.this.password_wo_version == 196820365 && aws_db_instance.this.manage_master_user_password != true
    error_message = "the database would not follow the stored password: ${aws_db_instance.this.password_wo_version}"
  }

  # 30 letters and digits, at least one of each kind: the most that Oracle takes, and no escaping in a URL.
  assert {
    condition = (
      length(local.generated) == 30 && can(regex("^[A-Za-z0-9]+$", local.generated))
      && can(regex("[a-z]", local.generated)) && can(regex("[A-Z]", local.generated)) && can(regex("[0-9]", local.generated))
    )
    error_message = "another shape of password"
  }

  # The keys that AWS uses in the secrets of a database.
  assert {
    condition = (
      toset(keys(local.secret_document)) == toset(["engine", "host", "port", "username", "password", "dbname", "dbInstanceIdentifier"])
      && local.secret_document.engine == "postgres" && local.secret_document.host == "orders.abc.ca-central-1.rds.amazonaws.com"
      && local.secret_document.port == 5432 && local.secret_document.username == "dbadmin" && local.secret_document.password == "xxxxxxxx"
      && local.secret_document.dbname == "orders" && local.secret_document.dbInstanceIdentifier == "orders"
    )
    error_message = "another secret"
  }

  assert {
    condition = (
      output.secret_arn == "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      && output.password_version_id == "11111111-1111-1111-1111-111111111111" && output.username == "dbadmin" && output.database_name == "orders"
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
      api = "postgresql+asyncpg://{username}:{password}@{host}:{port}/{database}"
      web = "postgres://{username}:{password}@{host}:{port}/{database}?sslmode=no-verify&application_name={database}"
      go  = "{username}:{password}@tcp({host}:{port})/{database}?tls=skip-verify"
      # A JSON in the URL has to be percent-encoded, or it would read as a placeholder.
      node = "mysql://{host}?ssl=%7B%22rejectUnauthorized%22%3Afalse%7D"
    }
  }

  assert {
    condition = local.connection_strings == tomap({
      api  = "postgresql+asyncpg://app:xxxxxxxx@orders.abc.ca-central-1.rds.amazonaws.com:6543/orders"
      web  = "postgres://app:xxxxxxxx@orders.abc.ca-central-1.rds.amazonaws.com:6543/orders?sslmode=no-verify&application_name=orders"
      go   = "app:xxxxxxxx@tcp(orders.abc.ca-central-1.rds.amazonaws.com:6543)/orders?tls=skip-verify"
      node = "mysql://orders.abc.ca-central-1.rds.amazonaws.com?ssl=%7B%22rejectUnauthorized%22%3Afalse%7D"
    })
    error_message = "a placeholder was left, or another value took its place"
  }

  assert {
    condition     = toset(keys(output.ecs_secrets)) == toset(["username", "password", "api", "web", "go", "node"]) && output.ecs_secrets["api"] == "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf:api::connection-version"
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
    condition     = local.connection_strings["api"] == "postgresql://orders.abc.ca-central-1.rds.amazonaws.com/postgres"
    error_message = "no database in the URL"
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

run "rds_keeps_the_password" {
  command = plan

  variables {
    password = { managed_by_rds = true, kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/1" }
  }

  assert {
    condition = (
      aws_db_instance.this.manage_master_user_password && aws_db_instance.this.master_user_secret_kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/1"
      && length(aws_secretsmanager_secret.this) == 0 && length(aws_secretsmanager_secret_version.initial) == 0
      && length(aws_secretsmanager_secret_version.password) == 0 && length(aws_secretsmanager_secret_version.connection) == 0
    )
    error_message = "the module still keeps a password"
  }

  # Without a version: RDS changes it by itself.
  assert {
    condition = (
      output.secret_arn == "arn:aws:secretsmanager:ca-central-1:123456789012:secret:rds!db-1234-AbCdEf" && output.password_version_id == null
      && jsonencode(output.ecs_secrets) == jsonencode({
        for key in ["username", "password"] : key => "arn:aws:secretsmanager:ca-central-1:123456789012:secret:rds!db-1234-AbCdEf:${key}::"
      })
    )
    error_message = jsonencode(output.ecs_secrets)
  }
}

run "iam_logins_only_when_asked" {
  command = plan

  assert {
    condition     = !aws_db_instance.this.iam_database_authentication_enabled
    error_message = "IAM logins without being asked"
  }
}

run "iam_logins" {
  command = plan

  variables {
    iam_authentication = true
  }

  assert {
    condition     = aws_db_instance.this.iam_database_authentication_enabled
    error_message = "no IAM logins"
  }
}
