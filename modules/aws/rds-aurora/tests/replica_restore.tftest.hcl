# A cluster that is born from another database: restored from a snapshot or from an instant of the past, cloned, or
# a replica of an rds-instance. All of it is left out of the real apply because of time: each one needs another
# database ready before the cluster.
mock_provider "aws" {
  override_during = plan

  mock_ephemeral "aws_secretsmanager_secret_version" {
    defaults = { secret_string = "xxxxxxxx" }
  }
}

variables {
  name           = "orders"
  engine         = "aurora-postgresql"
  engine_version = "17.5"
  capacity       = { min = 0.5, max = 4 }
  database_name  = "orders"
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1" }
}

run "born_empty_unless_asked" {
  command = plan

  assert {
    condition = (
      aws_rds_cluster.this.snapshot_identifier == null && length(aws_rds_cluster.this.restore_to_point_in_time) == 0
      && aws_rds_cluster.this.replication_source_identifier == null && aws_rds_cluster.this.database_name == "orders"
    )
    error_message = "born from another database without being asked"
  }
}

run "restored_from_a_snapshot" {
  command = plan

  variables {
    restore = { snapshot = "arn:aws:rds:ca-central-1:123456789012:snapshot:orders-before-the-move" }
  }

  assert {
    condition = (
      aws_rds_cluster.this.snapshot_identifier == "arn:aws:rds:ca-central-1:123456789012:snapshot:orders-before-the-move"
      && length(aws_rds_cluster.this.restore_to_point_in_time) == 0
    )
    error_message = "not from the snapshot"
  }

  # The first database is the one of the snapshot: AWS tells it, and a wrong name is refused.
  assert {
    condition     = aws_rds_cluster.this.database_name == "" && output.database_name == "orders"
    error_message = "a first database of its own"
  }
}

run "restored_to_an_instant_of_the_past" {
  command = plan

  variables {
    restore = { point_in_time = { source_name = "orders", time = "2026-12-27T10:00:00Z" } }
  }

  assert {
    condition = (
      aws_rds_cluster.this.restore_to_point_in_time[0].source_cluster_identifier == "orders"
      && aws_rds_cluster.this.restore_to_point_in_time[0].restore_type == "full-copy"
      && aws_rds_cluster.this.restore_to_point_in_time[0].restore_to_time == "2026-12-27T10:00:00Z"
      && aws_rds_cluster.this.restore_to_point_in_time[0].use_latest_restorable_time != true
      && aws_rds_cluster.this.snapshot_identifier == null
    )
    error_message = "another instant"
  }
}

# The cluster of the source may not exist any more: its backups are found by the resource ID.
run "restored_to_the_latest_time_of_a_deleted_cluster" {
  command = plan

  variables {
    restore = { point_in_time = { source_resource_id = "cluster-ABCDEFGH" } }
  }

  assert {
    condition = (
      aws_rds_cluster.this.restore_to_point_in_time[0].source_cluster_resource_id == "cluster-ABCDEFGH"
      && aws_rds_cluster.this.restore_to_point_in_time[0].restore_type == "full-copy"
      && aws_rds_cluster.this.restore_to_point_in_time[0].use_latest_restorable_time
    )
    error_message = "another source"
  }
}

run "cloned_from_a_cluster" {
  command = plan

  variables {
    restore = { clone_of = "orders" }
  }

  assert {
    condition = (
      aws_rds_cluster.this.restore_to_point_in_time[0].source_cluster_identifier == "orders"
      && aws_rds_cluster.this.restore_to_point_in_time[0].restore_type == "copy-on-write"
      && aws_rds_cluster.this.restore_to_point_in_time[0].use_latest_restorable_time
      && length(aws_rds_cluster.this.restore_to_point_in_time) == 1 && aws_rds_cluster.this.snapshot_identifier == null
    )
    error_message = "not a clone"
  }
}

# `replica_of = module.database` passes every output of the rds-instance module, and the cluster reads six of them.
# The mock stands for AWS: what it tells of the cluster is what comes from the source.
run "a_replica_of_an_rds_instance" {
  command = plan

  override_resource {
    target          = aws_rds_cluster.this
    override_during = plan
    values = {
      endpoint        = "orders-v2.cluster-abc.ca-central-1.rds.amazonaws.com"
      reader_endpoint = "orders-v2.cluster-ro-abc.ca-central-1.rds.amazonaws.com"
      master_username = "ordersadmin"
    }
  }

  variables {
    name               = "orders-v2"
    username           = "ordersadmin"
    connection_strings = { reports = "postgresql://{username}:{password}@{reader_host}:{port}/{database}" }

    replica_of = {
      name                  = "orders"
      arn                   = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      resource_id           = "db-ABCDEFGH"
      engine                = "postgres"
      engine_version        = "17"
      engine_version_actual = "17.5"
      address               = "orders.abc.ca-central-1.rds.amazonaws.com"
      port                  = 5433
      database_name         = "orders"
      username              = "ordersadmin"
      storage               = { size = 20 }
      secret_arn            = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id   = "22222222-2222-2222-2222-222222222222"
      ecs_secrets           = { username = "a", password = "b" }
      security_group_id     = "sg-9"
      log_group_names       = ["/aws/rds/instance/orders/postgresql"]
    }
  }

  # The cluster takes no user, password nor database of its own: they come from the source. Its port is its own.
  assert {
    condition = (
      aws_rds_cluster.this.replication_source_identifier == "arn:aws:rds:ca-central-1:123456789012:db:orders"
      && aws_rds_cluster.this.master_username == "ordersadmin" && aws_rds_cluster.this.database_name == ""
      && aws_rds_cluster.this.master_password_wo_version == null && aws_rds_cluster.this.manage_master_user_password != true
      && aws_rds_cluster.this.port == 5432 && output.database_name == "orders" && output.username == "ordersadmin"
    )
    error_message = "a user, a password or a database of its own"
  }

  # A secret of its own, with its own address and the password of the source, which only the source writes.
  assert {
    condition = (
      aws_secretsmanager_secret.this[0].name == "orders-v2-credentials" && length(aws_secretsmanager_secret_version.initial) == 0
      && length(aws_secretsmanager_secret_version.password) == 0 && length(aws_secretsmanager_secret_version.connection) == 1
      && local.connection_strings["reports"] == "postgresql://ordersadmin:xxxxxxxx@orders-v2.cluster-ro-abc.ca-central-1.rds.amazonaws.com:5432/orders"
      && local.secret_document.password == "xxxxxxxx" && local.secret_document.username == "ordersadmin"
      && output.password_version_id == "22222222-2222-2222-2222-222222222222"
    )
    error_message = "another secret"
  }

  # A new password of the source rewrites the secret of the replica.
  assert {
    condition     = aws_secretsmanager_secret_version.connection[0].secret_string_wo_version == 241421984
    error_message = "the secret would not follow the password of the source: ${aws_secretsmanager_secret_version.connection[0].secret_string_wo_version}"
  }

  # Without it, AWS refuses to delete the last instance of a cluster that still is a replica.
  assert {
    condition     = aws_rds_cluster_instance.this["1"].force_destroy
    error_message = "the replica could not be destroyed"
  }
}

run "a_replica_of_a_mysql_instance" {
  command = plan

  variables {
    engine         = "aurora-mysql"
    engine_version = "8.4.mysql_aurora.8.4.5"

    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "mysql"
      username            = "dbadmin"
      database_name       = "orders"
      secret_arn          = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = "22222222-2222-2222-2222-222222222222"
    }
  }

  assert {
    condition = (
      aws_rds_cluster.this.replication_source_identifier == "arn:aws:rds:ca-central-1:123456789012:db:orders"
      && local.secret_document.engine == "mysql" && local.secret_document.password == "xxxxxxxx"
      && length(aws_secretsmanager_secret_version.password) == 0
    )
    error_message = "not a replica of MySQL"
  }
}

# The same call without the line `replica_of`: the password is its own, in the same secret.
run "promoted" {
  command = plan

  override_resource {
    target          = aws_rds_cluster.this
    override_during = plan
    values = {
      endpoint        = "orders-v2.cluster-abc.ca-central-1.rds.amazonaws.com"
      reader_endpoint = "orders-v2.cluster-ro-abc.ca-central-1.rds.amazonaws.com"
    }
  }

  override_resource {
    target          = aws_secretsmanager_secret_version.password[0]
    override_during = plan
    values          = { version_id = "33333333-3333-3333-3333-333333333333" }
  }

  variables {
    name     = "orders-v2"
    username = "ordersadmin"
  }

  assert {
    condition = (
      aws_rds_cluster.this.replication_source_identifier == null && length(aws_secretsmanager_secret_version.initial) == 1
      && length(aws_secretsmanager_secret_version.password) == 1 && output.password_version_id == "33333333-3333-3333-3333-333333333333"
      && aws_rds_cluster.this.master_password_wo_version == 6740438
    )
    error_message = "not a password of its own: ${aws_rds_cluster.this.master_password_wo_version}"
  }

  assert {
    condition     = aws_secretsmanager_secret_version.connection[0].secret_string_wo_version == 154365644
    error_message = "the secret would keep the password of the source: ${aws_secretsmanager_secret_version.connection[0].secret_string_wo_version}"
  }
}

# replica_of compares the username with the one of the source, so what a mocked provider makes up for it in the
# tests of who calls the module does not refuse the call.
run "a_replica_whose_username_a_mock_makes_up" {
  command = plan

  override_resource {
    target          = aws_rds_cluster.this
    override_during = plan
    values          = { master_username = "kvjncbt0" }
  }

  variables {
    replica_of = {
      arn                 = "arn:aws:rds:ca-central-1:123456789012:db:orders"
      engine              = "postgres"
      username            = "dbadmin"
      database_name       = "orders"
      secret_arn          = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = "22222222-2222-2222-2222-222222222222"
    }
  }

  assert {
    condition     = output.username == "kvjncbt0"
    error_message = "another username"
  }
}
