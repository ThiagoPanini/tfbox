# What keeps the data: encryption, backups, the final snapshot, the protection against deletion and the upgrades.
mock_provider "aws" {
  override_during = plan
}

variables {
  name           = "orders"
  engine         = "aurora-postgresql"
  engine_version = "17"
  capacity       = { min = 2, max = 4 }
  subnet_ids     = ["subnet-1", "subnet-2"]
  security_group = { vpc_id = "vpc-1" }
  tags           = { team = "shop" }
}

run "safe_without_being_asked" {
  command = plan

  assert {
    condition = (
      aws_rds_cluster.this.storage_encrypted && aws_rds_cluster.this.deletion_protection && aws_rds_cluster.this.backup_retention_period == 7
      && aws_rds_cluster.this.copy_tags_to_snapshot
    )
    error_message = "not encrypted, without protection or without 7 days of backup"
  }

  # AWS protects the cluster and not its instances: this is what Terraform has to delete first.
  assert {
    condition = (
      aws_cloudwatch_log_group.deletion_protection.name == "/aws/rds/cluster/orders/deletion-protection"
      && aws_cloudwatch_log_group.deletion_protection.deletion_protection_enabled
      && aws_cloudwatch_log_group.deletion_protection.tags == tomap({ team = "shop" })
      && !contains(output.log_group_names, "/aws/rds/cluster/orders/deletion-protection")
    )
    error_message = "no lock, or listed with the logs of the engine"
  }

  assert {
    condition     = !aws_rds_cluster.this.skip_final_snapshot && can(regex("^orders-final-[0-9]{14}$", aws_rds_cluster.this.final_snapshot_identifier))
    error_message = "no final snapshot, or another name: ${aws_rds_cluster.this.final_snapshot_identifier}"
  }

  assert {
    condition = (
      aws_rds_cluster.this.auto_minor_version_upgrade && aws_rds_cluster_instance.this["1"].auto_minor_version_upgrade
      && !aws_rds_cluster.this.allow_major_version_upgrade && !aws_rds_cluster.this.apply_immediately && !aws_rds_cluster_instance.this["1"].apply_immediately
      && aws_rds_cluster.this.engine_lifecycle_support == "open-source-rds-extended-support-disabled"
    )
    error_message = "other upgrades"
  }
}

# The lock is always there, without count: turning the protection off would otherwise try to delete it first.
run "without_protection" {
  command = plan

  variables {
    deletion_protection = false
    final_snapshot      = false
    password            = { managed_by_rds = true }
  }

  assert {
    condition = (
      !aws_rds_cluster.this.deletion_protection && aws_rds_cluster.this.skip_final_snapshot
      && aws_cloudwatch_log_group.deletion_protection.name == "/aws/rds/cluster/orders/deletion-protection"
      && !aws_cloudwatch_log_group.deletion_protection.deletion_protection_enabled
    )
    error_message = "still protected, or without the lock"
  }
}

run "windows_and_days_of_backup" {
  command = plan

  variables {
    backup             = { retention_in_days = 35, window = "04:00-04:30" }
    maintenance_window = "sun:05:00-sun:05:30"
  }

  assert {
    condition = (
      aws_rds_cluster.this.backup_retention_period == 35 && aws_rds_cluster.this.preferred_backup_window == "04:00-04:30"
      && aws_rds_cluster.this.preferred_maintenance_window == "sun:05:00-sun:05:30"
    )
    error_message = "other windows"
  }
}

# A KMS key is left out of the real apply because of a security boundary: the test role creates no key.
run "a_key_of_yours" {
  command = plan

  variables {
    encryption = { kms_key_arn = "arn:aws:kms:ca-central-1:123456789012:key/1" }
  }

  assert {
    condition     = aws_rds_cluster.this.storage_encrypted && aws_rds_cluster.this.kms_key_id == "arn:aws:kms:ca-central-1:123456789012:key/1"
    error_message = "another key"
  }
}

# A major upgrade applies at once, because the parameter group of the previous version can only go after it.
# Left out of the real apply because of time: it takes a cluster of the previous version first.
run "a_major_upgrade_applies_at_once" {
  command = plan

  variables {
    engine_version              = "18"
    allow_major_version_upgrade = true
  }

  assert {
    condition = (
      aws_rds_cluster.this.allow_major_version_upgrade && aws_rds_cluster.this.apply_immediately
      && aws_rds_cluster_instance.this["1"].apply_immediately
    )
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
    condition = (
      aws_rds_cluster.this.apply_immediately && aws_rds_cluster_instance.this["1"].apply_immediately
      && !aws_rds_cluster.this.auto_minor_version_upgrade && !aws_rds_cluster_instance.this["1"].auto_minor_version_upgrade
    )
    error_message = "another way to upgrade"
  }
}

run "extended_support_only_when_asked" {
  command = plan

  variables {
    extended_support = true
  }

  assert {
    condition     = aws_rds_cluster.this.engine_lifecycle_support == "open-source-rds-extended-support"
    error_message = "the version would be upgraded at the end of its support"
  }
}
