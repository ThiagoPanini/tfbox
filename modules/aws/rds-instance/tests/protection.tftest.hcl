# What keeps the data: encryption, backups, the final snapshot, the protection against deletion and the upgrades.
mock_provider "aws" {
  override_during = plan
}

variables {
  name           = "orders"
  engine         = "postgres"
  engine_version = "17"
  instance_class = "db.t4g.micro"
  storage        = { size = 20 }
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1" }
}

run "safe_without_being_asked" {
  command = plan

  assert {
    condition     = aws_db_instance.this.storage_encrypted && aws_db_instance.this.deletion_protection && aws_db_instance.this.backup_retention_period == 7 && aws_db_instance.this.copy_tags_to_snapshot
    error_message = "not encrypted, without protection or without 7 days of backup"
  }

  assert {
    condition     = !aws_db_instance.this.skip_final_snapshot && can(regex("^orders-final-[0-9]{14}$", aws_db_instance.this.final_snapshot_identifier))
    error_message = "no final snapshot, or another name: ${aws_db_instance.this.final_snapshot_identifier}"
  }

  assert {
    condition = (
      aws_db_instance.this.auto_minor_version_upgrade && !aws_db_instance.this.allow_major_version_upgrade && !aws_db_instance.this.apply_immediately
      && aws_db_instance.this.engine_lifecycle_support == "open-source-rds-extended-support-disabled"
    )
    error_message = "other upgrades"
  }

  assert {
    condition     = length(aws_db_instance_automated_backups_replication.this) == 0
    error_message = "a copy of the backups without being asked"
  }
}

run "without_protection" {
  command = plan

  variables {
    deletion_protection = false
    final_snapshot      = false
  }

  assert {
    condition     = !aws_db_instance.this.deletion_protection && aws_db_instance.this.skip_final_snapshot
    error_message = "still protected"
  }
}

run "windows_and_days_of_backup" {
  command = plan

  variables {
    backup             = { retention_in_days = 35, window = "04:00-04:30" }
    maintenance_window = "sun:05:00-sun:05:30"
  }

  assert {
    condition     = aws_db_instance.this.backup_retention_period == 35 && aws_db_instance.this.backup_window == "04:00-04:30" && aws_db_instance.this.maintenance_window == "sun:05:00-sun:05:30"
    error_message = "other windows"
  }
}

# A copy in another region is left out of the real apply because of a security boundary: the test role only reaches the region of the tests.
run "a_copy_of_the_backups_in_another_region" {
  command = plan

  override_resource {
    target          = aws_db_instance.this
    override_during = plan
    values          = { arn = "arn:aws:rds:ca-central-1:123456789012:db:orders" }
  }

  variables {
    backup = { copy = { region = "us-west-2", kms_key_arn = "arn:aws:kms:us-west-2:123456789012:key/1" } }
  }

  assert {
    condition = (
      aws_db_instance_automated_backups_replication.this[0].region == "us-west-2" && aws_db_instance_automated_backups_replication.this[0].kms_key_id == "arn:aws:kms:us-west-2:123456789012:key/1"
      && aws_db_instance_automated_backups_replication.this[0].retention_period == 7 && aws_db_instance_automated_backups_replication.this[0].source_db_instance_arn == "arn:aws:rds:ca-central-1:123456789012:db:orders"
    )
    error_message = "another copy"
  }
}

# A KMS key is left out of the real apply because of a security boundary: the test role creates no key.
run "a_key_of_yours" {
  command = plan

  variables {
    encryption = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/1" }
  }

  assert {
    condition     = aws_db_instance.this.storage_encrypted && aws_db_instance.this.kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/1"
    error_message = "another key"
  }
}

run "encryption_off_only_by_name" {
  command = plan

  variables {
    encryption = { enabled = false }
  }

  assert {
    condition     = !aws_db_instance.this.storage_encrypted
    error_message = "still encrypted"
  }
}

# A major upgrade applies at once, because the parameter group of the previous version can only go after it.
run "a_major_upgrade_applies_at_once" {
  command = plan

  variables {
    engine_version              = "18"
    allow_major_version_upgrade = true
  }

  assert {
    condition     = aws_db_instance.this.allow_major_version_upgrade && aws_db_instance.this.apply_immediately
    error_message = "the upgrade would wait for the window"
  }
}

run "changes_at_once_when_asked" {
  command = plan

  variables {
    apply_immediately          = true
    auto_minor_version_upgrade = false
  }

  assert {
    condition     = aws_db_instance.this.apply_immediately && !aws_db_instance.this.auto_minor_version_upgrade
    error_message = "another way to upgrade"
  }
}

run "extended_support_only_when_asked" {
  command = plan

  variables {
    extended_support = true
  }

  assert {
    condition     = aws_db_instance.this.engine_lifecycle_support == "open-source-rds-extended-support"
    error_message = "the version would be upgraded at the end of its support"
  }
}
