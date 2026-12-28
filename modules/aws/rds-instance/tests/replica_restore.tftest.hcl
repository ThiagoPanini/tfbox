# Another database from this one: a read replica, a second zone and a restore from a backup.
# All of them are left out of the real apply because of time: each one adds from 7 to 18 minutes.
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
    address  = "orders-replica.abc.ca-central-1.rds.amazonaws.com"
    username = "ordersadmin"
  }
}

variables {
  name           = "orders-replica"
  instance_class = "db.t4g.micro"
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1" }

  # What `replica_of = module.database` reads from the primary.
  replica_of = {
    arn                 = "arn:aws:rds:us-east-1:123456789012:db:orders"
    engine              = "postgres"
    engine_version      = "17"
    port                = 5433
    database_name       = "orders"
    secret_arn          = "arn:aws:secretsmanager:us-east-1:123456789012:secret:orders-credentials-AbCdEf"
    password_version_id = "11111111-1111-1111-1111-111111111111"
    storage             = { size = 50 }
  }
}

run "a_replica_takes_from_the_primary" {
  command = plan

  variables {
    connection_strings = { reports = "postgresql://{username}:{password}@{host}:{port}/{database}" }
  }

  assert {
    condition = (
      aws_db_instance.this.replicate_source_db == "arn:aws:rds:us-east-1:123456789012:db:orders" && aws_db_instance.this.port == 5433 && output.port == 5433
      && aws_db_instance.this.max_allocated_storage == 100 && aws_db_parameter_group.this.family == "postgres17"
      && output.engine == "postgres" && output.engine_version == "17" && output.database_name == "orders" && output.storage.size == 50
    )
    error_message = "not what the primary has"
  }

  # AWS takes no final snapshot of a replica, and keeps no backup of it unless asked.
  assert {
    condition     = aws_db_instance.this.skip_final_snapshot && aws_db_instance.this.backup_retention_period == 0 && aws_db_instance.this.deletion_protection && !aws_db_instance.this.publicly_accessible
    error_message = "a replica with a final snapshot or backups, or without protection"
  }

  # A secret of its own, with its own address and the password of the primary, which only the primary writes.
  assert {
    condition = (
      aws_secretsmanager_secret.this[0].name == "orders-replica-credentials" && length(aws_secretsmanager_secret_version.initial) == 0
      && length(aws_secretsmanager_secret_version.password) == 0 && length(aws_secretsmanager_secret_version.connection) == 1
      && local.connection_strings["reports"] == "postgresql://ordersadmin:xxxxxxxx@orders-replica.abc.ca-central-1.rds.amazonaws.com:5433/orders"
      && output.password_version_id == "11111111-1111-1111-1111-111111111111"
    )
    error_message = "another secret"
  }
}

run "a_replica_upgraded_before_its_primary" {
  command = plan

  variables {
    engine_version              = "18"
    allow_major_version_upgrade = true
  }

  assert {
    condition     = aws_db_instance.this.engine_version == "18" && aws_db_instance.this.apply_immediately && aws_db_parameter_group.this.family == "postgres18"
    error_message = "the version of the primary was kept"
  }
}

run "a_replica_keeps_backups_when_asked" {
  command = plan

  variables {
    backup = { retention_in_days = 3 }
  }

  assert {
    condition     = aws_db_instance.this.backup_retention_period == 3
    error_message = "other backups"
  }
}

# AWS takes no final snapshot of a replica, so nothing needs its option group after it.
run "the_option_group_of_a_replica_goes_with_it" {
  command = plan

  variables {
    replica_of = {
      arn                 = "arn:aws:rds:us-east-1:123456789012:db:orders"
      engine              = "mariadb"
      engine_version      = "11.8"
      port                = 3306
      database_name       = "orders"
      secret_arn          = "arn:aws:secretsmanager:us-east-1:123456789012:secret:orders-credentials-AbCdEf"
      password_version_id = "11111111-1111-1111-1111-111111111111"
      storage             = { size = 50 }
    }
    options = { MARIADB_AUDIT_PLUGIN = {} }
  }

  assert {
    condition     = !aws_db_option_group.this[0].skip_destroy
    error_message = "the group would stay behind"
  }
}

run "one_zone_unless_asked" {
  command = plan

  assert {
    condition     = !aws_db_instance.this.multi_az
    error_message = "a second zone without being asked"
  }
}

run "a_second_zone" {
  command = plan

  variables {
    multi_az = true
  }

  assert {
    condition     = aws_db_instance.this.multi_az
    error_message = "no second zone"
  }
}

run "restored_from_a_snapshot" {
  command = plan

  variables {
    replica_of     = null
    engine         = "postgres"
    engine_version = "17"
    storage        = { size = 20 }
    restore        = { snapshot = "orders-final-20261227120000" }
  }

  assert {
    condition     = aws_db_instance.this.snapshot_identifier == "orders-final-20261227120000" && length(aws_db_instance.this.restore_to_point_in_time) == 0
    error_message = "not from the snapshot"
  }
}

run "restored_to_a_point_in_time" {
  command = plan

  variables {
    replica_of     = null
    engine         = "postgres"
    engine_version = "17"
    storage        = { size = 20 }
    restore        = { point_in_time = { source_name = "orders", time = "2026-12-27T10:00:00Z" } }
  }

  assert {
    condition = (
      aws_db_instance.this.restore_to_point_in_time[0].source_db_instance_identifier == "orders"
      && aws_db_instance.this.restore_to_point_in_time[0].restore_time == "2026-12-27T10:00:00Z"
      && aws_db_instance.this.restore_to_point_in_time[0].use_latest_restorable_time != true
    )
    error_message = "another point in time"
  }
}

run "restored_to_the_latest_time_of_the_backups" {
  command = plan

  variables {
    replica_of     = null
    engine         = "postgres"
    engine_version = "17"
    storage        = { size = 20 }
    restore        = { point_in_time = { backup_arn = "arn:aws:rds:ca-central-1:123456789012:auto-backup:ab-1234" } }
  }

  assert {
    condition = (
      aws_db_instance.this.restore_to_point_in_time[0].source_db_instance_automated_backups_arn == "arn:aws:rds:ca-central-1:123456789012:auto-backup:ab-1234"
      && aws_db_instance.this.restore_to_point_in_time[0].use_latest_restorable_time
    )
    error_message = "another source"
  }
}
