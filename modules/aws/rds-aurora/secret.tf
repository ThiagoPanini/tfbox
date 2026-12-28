locals {
  # Named so that the unit tests can look at it: an ephemeral resource cannot be asserted.
  generated = ephemeral.random_password.this.result

  # Without a database of its own, PostgreSQL still has this one.
  connection_strings = local.managed_password ? {} : {
    for key, template in var.connection_strings : key => replace(replace(replace(replace(replace(replace(template,
      "{username}", aws_rds_cluster.this.master_username),
      "{password}", local.password),
      "{host}", aws_rds_cluster.this.endpoint),
      "{reader_host}", aws_rds_cluster.this.reader_endpoint),
      "{port}", local.port),
    "{database}", coalesce(var.database_name, "postgres"))
  }

  # The keys that AWS uses in the secrets of a cluster, which RDS Proxy and the rotation functions read, and
  # one for each connection string.
  secret_document = merge(local.connection_strings, {
    engine              = local.postgresql ? "postgres" : "mysql"
    host                = aws_rds_cluster.this.endpoint
    port                = local.port
    username            = aws_rds_cluster.this.master_username
    password            = local.password
    dbname              = var.database_name
    dbClusterIdentifier = aws_rds_cluster.this.cluster_identifier
  })
}

resource "aws_secretsmanager_secret" "this" {
  count = local.managed_password ? 0 : 1

  name        = "${var.name}-credentials"
  description = "Master user and connection strings of the Aurora cluster ${var.name}"
  kms_key_id  = var.password.kms_key_arn
  # It is of no use without the cluster, and a recovery window would hold its name.
  recovery_window_in_days = 0
  tags                    = var.tags
}

# AWS gives AWSCURRENT to the first version of a secret, and later AWSPREVIOUS. This one takes both, because
# the provider fails to replace a version whose label has moved, and the one of the password is replaced.
resource "aws_secretsmanager_secret_version" "initial" {
  count = local.replica || local.managed_password ? 0 : 1

  secret_id                = aws_secretsmanager_secret.this[0].id
  secret_string_wo         = "{}"
  secret_string_wo_version = 1
  version_stages           = ["initial"]

  lifecycle {
    ignore_changes = [version_stages]
  }
}

# No punctuation, to fit in any connection string, and at least one character of each of the other kinds.
ephemeral "random_password" "this" {
  length      = 30
  special     = false
  min_lower   = 1
  min_upper   = 1
  min_numeric = 1
}

# Stored before the cluster exists: if its creation fails, the next apply finds the same password.
# In plain text, so that a test of who calls the module, with a mocked provider, does not have to make up JSON.
# A replica has the password of its source until the promotion, when it gets this one.
resource "aws_secretsmanager_secret_version" "password" {
  count = local.replica || local.managed_password ? 0 : 1

  secret_id                = aws_secretsmanager_secret_version.initial[0].secret_id
  secret_string_wo         = local.generated
  secret_string_wo_version = var.password.version
  version_stages           = ["password-${var.password.version}"]
}

# Read back by the ID of the version, which holds the read until the version exists.
ephemeral "aws_secretsmanager_secret_version" "password" {
  count = local.managed_password ? 0 : 1

  # The one of a replica is in the secret of its source, in the region of that secret.
  region     = local.replica ? split(":", var.replica_of.secret_arn)[3] : null
  secret_id  = local.replica ? var.replica_of.secret_arn : aws_secretsmanager_secret_version.password[0].secret_id
  version_id = local.replica ? var.replica_of.password_version_id : aws_secretsmanager_secret_version.password[0].version_id
}

resource "aws_secretsmanager_secret_version" "connection" {
  count = local.managed_password ? 0 : 1

  secret_id        = aws_secretsmanager_secret.this[0].id
  secret_string_wo = jsonencode(local.secret_document)
  # Changes with anything that goes into the secret.
  secret_string_wo_version = parseint(substr(sha1(jsonencode([
    var.connection_strings, var.engine, aws_rds_cluster.this.endpoint, aws_rds_cluster.this.reader_endpoint, local.port,
    aws_rds_cluster.this.master_username, var.database_name,
    local.replica ? var.replica_of.password_version_id : aws_secretsmanager_secret_version.password[0].version_id,
  ])), 0, 7), 16)
  version_stages = ["AWSCURRENT"]
}
